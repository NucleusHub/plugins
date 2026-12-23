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
        top.present(controller, animated: true)
        load(episode)
    }

    private func load(_ wanted: LocalEpisode?) {
        guard let host else { return }
        // The finished file must not be saved or counted as whatever loads next (a whole show, with no episode yet).
        controller?.player?.replaceCurrentItem(with: nil)
        counted = false
        episode = nil
        duration = 0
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
                let stream = try await api.play(playable.id, next?.id)
                guard !Task.isCancelled, let url = URL(string: stream.url, relativeTo: host.serverURL)?.absoluteURL else { return }
                episode = next
                duration = stream.duration ?? 0
                start(url, playable, from: PlaybackRules.resumeAt(progress, next))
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

/// The system player with a spinner while the server gets the file ready, and a word when it's closed.
final class PlayerController: AVPlayerViewController {
    var onClose: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .large)

    override func viewDidLoad() {
        super.viewDidLoad()
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        guard let overlay = contentOverlayView else { return }
        overlay.addSubview(spinner)
        NSLayoutConstraint.activate([spinner.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                                     spinner.centerYAnchor.constraint(equalTo: overlay.centerYAnchor)])
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        onClose?()
        onClose = nil
    }

    func showSpinner(_ on: Bool) {
        loadViewIfNeeded()
        on ? spinner.startAnimating() : spinner.stopAnimating()
    }
}
