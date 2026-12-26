import AVKit
import UIKit
import WatchlistPluginKit

/// What the player needs to know about a title.
struct Playable {
    let id: String
    let title: String
    let isShow: Bool
    /// Nil when not asked for yet.
    var episodes: [LocalEpisode]?
    /// The watchlist title that keeps the progress; nil when it isn't in the watchlist.
    let itemID: String?
}

/// Plays files from the server in the system's full-screen player, keeps the title's progress and goes on to the next episode.
@MainActor
final class LocalPlayer {
    static let shared = LocalPlayer()

    private var controller: PlayerController?
    private var playable: Playable?
    private var host: (any WatchlistHost)?
    private var episode: LocalEpisode?
    private var duration = 0.0
    /// The current file is already counted as watched, so its position no longer matters.
    private var counted = false
    private var loading: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var watching: [NSKeyValueObservation] = []
    private var stream: LocalStream?
    private var tracks: LocalTracks?
    private var captions: Captions?
    private var captionsLoading: Task<Void, Never>?
    private var clock: Any?
    private var ended: (any NSObjectProtocol)?

    /// `episode` nil: a movie, or wherever a show was left.
    func play(_ playable: Playable, episode: LocalEpisode? = nil, host: any WatchlistHost) {
        guard controller == nil, let top = Self.topController else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let player = AVPlayer()
        let controller = PlayerController()
        controller.player = player
        // Without background playback a floating window would only freeze.
        controller.allowsPictureInPicturePlayback = false
        controller.onClose = { [weak self] in self?.close() }
        self.controller = controller
        self.playable = playable
        self.host = host
        watching = [player.observe(\.timeControlStatus) { [weak self] player, _ in
            let paused = player.timeControlStatus == .paused
            Task { @MainActor in if paused { self?.save() } }
        }]
        saving = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if let self, self.controller?.player?.rate ?? 0 > 0 { self.save() }
            }
        }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.showCaption(at: time.seconds) }
        }
        top.present(controller, animated: true)
        load(episode)
    }

    /// `tracks` nil: the languages picked last time. `from`: the moment to go on from after changing tracks.
    private func load(_ wanted: LocalEpisode?, tracks request: TrackRequest? = nil, from spot: PluginTitle.Resume? = nil) {
        guard let host else { return }
        // The finished file must not be saved or counted as whatever loads next (a whole show, with no episode yet).
        controller?.player?.replaceCurrentItem(with: nil)
        counted = false
        episode = nil
        duration = 0
        stream = nil
        tracks = nil
        showCaptions(nil)
        controller?.setMenu(nil)
        controller?.showSpinner(true)
        loading?.cancel()
        loading = Task {
            do {
                let api = LocalAPI(host: host)
                guard var playable else { return }
                if playable.isShow, playable.episodes == nil {
                    playable.episodes = try await api.details(playable.id).episodes ?? []
                    guard !Task.isCancelled else { return }
                    self.playable = playable
                }
                let progress = playable.itemID.flatMap { host.progress(of: $0) }
                let next = wanted ?? PlaybackRules.episodeToPlay(progress, playable.episodes)
                if playable.isShow, next == nil { throw URLError(.fileDoesNotExist) }
                let stream = try await api.play(playable.id, next?.id, tracks: request ?? .languages(.load()))
                guard !Task.isCancelled, let url = URL(string: stream.url, relativeTo: host.serverURL)?.absoluteURL else { return }
                episode = next
                duration = stream.duration ?? 0
                self.stream = stream
                tracks = stream.tracks
                updateMenu()
                showCaptions(stream.tracks?.selected.subtitle)
                start(url, playable, from: spot.map { PlaybackRules.samePlace($0.position, from: $0.duration, to: duration) }
                    ?? PlaybackRules.resumeAt(progress, next, duration: duration))
            } catch {
                if !Task.isCancelled { fail() }
            }
        }
    }

    private func start(_ url: URL, _ playable: Playable, from position: Double) {
        let item = AVPlayerItem(url: url)
        item.externalMetadata = [
            Self.metadata(.commonIdentifierTitle, playable.title),
            episode.map { Self.metadata(.iTunesMetadataTrackSubTitle, Self.label($0)) },
        ].compactMap { $0 }
        watching = Array(watching.prefix(1)) + [item.observe(\.status) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor in self?.changed(status, from: position) }
        }]
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
        controller?.player?.replaceCurrentItem(with: item)
    }

    private func changed(_ status: AVPlayerItem.Status, from position: Double) {
        guard let player = controller?.player else { return }
        switch status {
        case .readyToPlay:
            controller?.showSpinner(false)
            guard position > 0 else { return player.play() }
            // Left to itself the player starts at the nearest keyframe, which can be ten seconds off.
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600),
                        toleranceAfter: .zero) { _ in Task { @MainActor in player.play() } }
        case .failed: fail()
        default: break
        }
    }

    private func finished() {
        count()
        if let next = PlaybackRules.episodeAfter(episode, playable?.episodes) { load(next) } else { controller?.dismiss(animated: true) }
    }

    private func fail() {
        guard let controller, controller.presentedViewController == nil else { return }
        controller.showSpinner(false)
        let alert = UIAlertController(title: String(localized: "Couldn't play this"),
                                      message: String(localized: "Your media server may be off, or the file can't be played."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Close"), style: .default) { _ in controller.dismiss(animated: true) })
        controller.present(alert, animated: true)
    }

    // MARK: Audio and subtitles

    private func updateMenu() {
        guard let tracks, tracks.hasChoice else { controller?.setMenu(nil); return }
        var sections: [UIMenu] = []
        if tracks.audio.count > 1 {
            let rows = TrackRow.rows(tracks.audio.map { ($0.language, $0.title, $0.version) })
            sections.append(UIMenu(title: String(localized: "Audio"), options: [.displayInline, .singleSelection], children: zip(tracks.audio, rows).map { track, row in
                UIAction(title: row.label, subtitle: row.detail.isEmpty ? nil : row.detail, state: tracks.isPlaying(track) ? .on : .off) { [weak self] _ in self?.pick(track) }
            }))
        }
        if !tracks.subtitles.isEmpty {
            let rows = TrackRow.rows(tracks.subtitles.map { ($0.language, $0.title, nil) })
            let off = UIAction(title: String(localized: "Off"), state: tracks.selected.subtitle == nil ? .on : .off) { [weak self] _ in self?.pick(subtitle: nil) }
            sections.append(UIMenu(title: String(localized: "Subtitles"), options: [.displayInline, .singleSelection], children: [off] + zip(tracks.subtitles, rows).map { track, row in
                let detail = [row.detail, track.forced ? String(localized: "Foreign parts only") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                return UIAction(title: row.label, subtitle: detail.isEmpty ? nil : detail, state: tracks.selected.subtitle == track.index ? .on : .off) { [weak self] _ in self?.pick(subtitle: track.index) }
            }))
        }
        controller?.setMenu(UIMenu(children: sections))
    }

    func pick(_ track: LocalTracks.Audio) {
        guard let tracks, !tracks.isPlaying(track) else { return }
        var languages = TrackLanguages.load()
        languages.audio = track.language
        languages.save()
        var selection = tracks.selected
        selection.audio = track.index
        reload(track.source == selection.source ? .exact(selection) : .version(source: track.source, audio: track.index, languages))
    }

    /// Text switches on the spot; subtitles drawn into the video need a new stream.
    func pick(subtitle index: Int?) {
        guard var tracks else { return }
        var languages = TrackLanguages.load()
        languages.subtitles = tracks.subtitle(index)?.language
        languages.save()
        let drawn = tracks.subtitle(index)?.burn == true || tracks.subtitle(tracks.selected.subtitle)?.burn == true
        tracks.selected.subtitle = index
        if drawn { return reload(.exact(tracks.selected)) }
        self.tracks = tracks
        updateMenu()
        showCaptions(index)
    }

    private func reload(_ request: TrackRequest) {
        let spot = spot
        save()
        load(episode, tracks: request, from: spot)
    }

    private func showCaptions(_ index: Int?) {
        captionsLoading?.cancel()
        captions = nil
        controller?.showCaption("")
        guard let host, let stream, let track = tracks?.subtitle(index), !track.burn else { return }
        captionsLoading = Task {
            do {
                let loaded = try await LocalAPI(host: host).captions(stream, track.index)
                if !Task.isCancelled { captions = loaded }
            } catch {
                guard !Task.isCancelled else { return }
                controller?.showCaption(String(localized: "Couldn't load the subtitles"))
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { controller?.showCaption("") }
            }
        }
    }

    private func showCaption(at time: Double) {
        if let captions { controller?.showCaption(captions.text(at: time)) }
    }

    // MARK: Progress

    private var spot: PluginTitle.Resume? {
        guard let item = controller?.player?.currentItem, item.status == .readyToPlay else { return nil }
        let length = item.duration.seconds.isFinite && item.duration.seconds > 0 ? item.duration.seconds : duration
        let position = item.currentTime().seconds
        return length > 0 && position.isFinite ? .init(position: position, duration: length) : nil
    }

    private func save() {
        guard !counted, let itemID = playable?.itemID, let spot, spot.position >= 5 else { return }
        host?.savePosition(spot, episode: episode?.id, of: itemID)
    }

    private func count() {
        guard !counted else { return }
        counted = true
        if let itemID = playable?.itemID { host?.markWatched(itemID, episode: episode?.id) }
    }

    private func close() {
        if let spot, spot.fraction >= PlaybackRules.finished { count() } else { save() }
        loading?.cancel()
        saving?.cancel()
        captionsLoading?.cancel()
        if let clock { controller?.player?.removeTimeObserver(clock) }
        clock = nil
        captions = nil
        stream = nil
        tracks = nil
        watching = []
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        // Drops the connection to the server.
        controller?.player?.replaceCurrentItem(with: nil)
        controller = nil
        playable = nil
        host = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Helpers

    static func label(_ e: LocalEpisode) -> String {
        ["S\(e.season) E\(e.episode)", e.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func metadata(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = id
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }

    private static var topController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// The system player with a spinner while the server gets the file ready, subtitles, a button for picking tracks, and a word when it's closed.
final class PlayerController: AVPlayerViewController, UIGestureRecognizerDelegate {
    var onClose: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .large)
    private let caption = CaptionLabel()
    private let tracksButton = MenuButton(type: .system)
    private var hiding: Task<Void, Never>?

    /// The player listens to hardware keys, and opening a menu on it would bring up the on-screen keyboard.
    override var inputView: UIView? { UIView() }

    override func viewDidLoad() {
        super.viewDidLoad()
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        caption.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = contentOverlayView {
            overlay.addSubview(spinner)
            overlay.addSubview(caption)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
                caption.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                caption.widthAnchor.constraint(lessThanOrEqualTo: overlay.safeAreaLayoutGuide.widthAnchor, constant: -32),
                caption.bottomAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            ])
        }

        var look = UIButton.Configuration.gray()
        look.image = UIImage(systemName: "captions.bubble")
        look.baseForegroundColor = .white
        look.baseBackgroundColor = .black.withAlphaComponent(0.55)
        look.cornerStyle = .capsule
        look.contentInsets = .init(top: 12, leading: 16, bottom: 12, trailing: 16)
        tracksButton.configuration = look
        tracksButton.accessibilityLabel = String(localized: "Audio and subtitles")
        tracksButton.showsMenuAsPrimaryAction = true
        tracksButton.isHidden = true
        tracksButton.onMenu = { [weak self] open in open ? self?.hiding?.cancel() : self?.showButton() }
        tracksButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tracksButton)
        NSLayoutConstraint.activate([
            tracksButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tracksButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
        ])
        // The system doesn't say when its controls show, so the button follows the same tap.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        hiding?.cancel()
        onClose?()
        onClose = nil
    }

    func showSpinner(_ on: Bool) {
        loadViewIfNeeded()
        on ? spinner.startAnimating() : spinner.stopAnimating()
    }

    func showCaption(_ text: String) {
        guard caption.text ?? "" != text else { return }
        caption.text = text
        caption.isHidden = text.isEmpty
    }

    func setMenu(_ menu: UIMenu?) {
        loadViewIfNeeded()
        tracksButton.menu = menu
        if menu == nil { tracksButton.isHidden = true } else { showButton() }
    }

    private func showButton() {
        hiding?.cancel()
        guard tracksButton.menu != nil else { return }
        view.bringSubviewToFront(tracksButton)
        tracksButton.isHidden = false
        // VoiceOver has no taps on the picture to bring it back with.
        guard !UIAccessibility.isVoiceOverRunning else { return }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.tracksButton.isHidden = true }
        }
    }

    @objc private func tapped() {
        if tracksButton.isHidden { showButton() } else { hiding?.cancel(); tracksButton.isHidden = true }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view?.isDescendant(of: tracksButton) != true
    }
}

/// Tells when its menu opens and closes, so it doesn't vanish underneath.
private final class MenuButton: UIButton {
    var onMenu: ((Bool) -> Void)?

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenu?(true)
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        onMenu?(false)
    }
}

private final class CaptionLabel: UILabel {
    private let inset = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .medium), maximumPointSize: 34)
        adjustsFontForContentSizeCategory = true
        textColor = .white
        textAlignment = .center
        numberOfLines = 0
        backgroundColor = .black.withAlphaComponent(0.6)
        layer.cornerRadius = 8
        layer.masksToBounds = true
        isHidden = true
        accessibilityIdentifier = "player.caption"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines lines: Int) -> CGRect {
        super.textRect(forBounds: bounds.inset(by: inset), limitedToNumberOfLines: lines)
            .inset(by: .init(top: -inset.top, left: -inset.left, bottom: -inset.bottom, right: -inset.right))
    }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
}
