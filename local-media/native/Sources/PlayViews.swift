import NucleusUI
import SwiftUI
import WatchlistPluginKit

/// On a title's page: asks the server whether it has the title, and offers to play it.
struct TitlePlayView: View {
    let context: ItemSectionContext
    @State private var match: LocalMatch?

    var body: some View {
        Group {
            if let match, let playable = playable(match) {
                PlaySection(playable: playable, host: context.host)
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: "\(context.kind.rawValue):\(context.tmdbID ?? 0):\(context.title):\(context.host.serverURL?.absoluteString ?? "")") { await find() }
        .onDisappear { context.offerPlay(nil) }
        .onAppear { offer() }
    }

    private func playable(_ match: LocalMatch) -> Playable? {
        guard match.available, let id = match.id, context.kind == .movie || match.episodes?.isEmpty == false else { return nil }
        return Playable(id: id, title: context.title, isShow: context.kind == .show, episodes: match.episodes, itemID: context.itemID)
    }

    private func find() async {
        match = context.host.serverURL == nil ? nil
            : try? await LocalAPI(host: context.host).match(context.kind, tmdbID: context.tmdbID, title: context.title, year: context.year)
        if !Task.isCancelled { offer() }
    }

    private func offer() {
        guard let match, let playable = playable(match) else { return context.offerPlay(nil) }
        let host = context.host
        context.offerPlay { LocalPlayer.shared.play(playable, host: host) }
    }
}

/// "On your server": play or resume, and the episodes of a show.
struct PlaySection: View {
    let playable: Playable
    let host: any WatchlistHost
    @State private var open = false
    @State private var season: Int?

    var body: some View {
        let progress = playable.itemID.flatMap { host.progress(of: $0) }
        let next = PlaybackRules.episodeToPlay(progress, playable.episodes)
        let resume = PlaybackRules.resumeAt(progress, next)
        NucleusSection("On your server", footer: playable.itemID == nil ? Text("Add it to your watchlist to keep your place.") : nil) {
            Button { play(next) } label: {
                NucleusRow(resume > 0 ? "Resume at \(PlaybackRules.clock(resume))" : "Play",
                           subtitle: next.map { Text(verbatim: LocalPlayer.label($0)) }, icon: IconTile("play.fill", tint: .indigo))
            }
            .buttonStyle(NucleusRowButtonStyle())
            if let episodes = playable.episodes, !episodes.isEmpty {
                Button { Haptics.selection(); withAnimation(NucleusMotion.quick) { open.toggle() } } label: {
                    NucleusRow("Episodes", icon: IconTile("list.bullet", tint: .slate)) {
                        HStack(spacing: 8) {
                            Text(verbatim: "\(episodes.count)").foregroundStyle(Nucleus.secondaryText)
                            Chevron().rotationEffect(.degrees(open ? 90 : 0))
                        }
                    }
                }
                .buttonStyle(NucleusRowButtonStyle())
                if open { list(episodes, current: season ?? next?.season ?? episodes[0].season) }
            }
        }
    }

    @ViewBuilder
    private func list(_ episodes: [LocalEpisode], current: Int) -> some View {
        let seasons = episodes.reduce(into: [Int]()) { if !$0.contains($1.season) { $0.append($1.season) } }
        if seasons.count > 1 {
            Menu {
                ForEach(seasons, id: \.self) { n in Button { season = n } label: { seasonName(n) } }
            } label: {
                HStack {
                    seasonName(current).font(.system(size: 16, weight: .semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(Nucleus.accent)
                .padding(.horizontal, 16).frame(minHeight: 48).contentShape(Rectangle())
            }
        }
        ForEach(episodes.filter { $0.season == current }) { e in
            Button { play(e) } label: {
                HStack(spacing: 12) {
                    Text(verbatim: LocalPlayer.label(e)).font(.system(size: 16)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                    Spacer()
                    if let duration = e.duration, duration > 0 {
                        Text(verbatim: PlaybackRules.clock(duration)).font(.system(size: 14).monospacedDigit()).foregroundStyle(Nucleus.secondaryText)
                    }
                }
                .padding(.horizontal, 16).frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(NucleusRowButtonStyle())
        }
    }

    private func seasonName(_ n: Int) -> Text { n == 0 ? Text("Specials") : Text("Season \(n)") }

    private func play(_ episode: LocalEpisode?) {
        Haptics.tap()
        LocalPlayer.shared.play(playable, episode: episode, host: host)
    }
}

/// A title on the server that TMDb doesn't know, so the app has no page for it.
struct LocalTitleView: View {
    let id: String
    let host: any WatchlistHost
    @State private var details: LocalDetails?
    @State private var failed = false

    var body: some View {
        NucleusPage {
            if let details {
                VStack(spacing: 14) {
                    ServerPoster(id: id, tag: details.poster, host: host, cornerRadius: 22)
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .frame(maxWidth: 200)
                    Text(verbatim: details.title)
                        .font(.system(size: 26, weight: .bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Nucleus.primaryText)
                    if let year = details.year {
                        Text(verbatim: String(year)).font(.system(size: 15)).foregroundStyle(Nucleus.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
                if details.type == "movie" || details.episodes?.isEmpty == false {
                    PlaySection(playable: Playable(id: id, title: details.title, isShow: details.type != "movie", episodes: details.episodes, itemID: nil),
                                host: host)
                }
                if let overview = details.overview, !overview.isEmpty {
                    Text(verbatim: overview)
                        .font(.system(size: 15))
                        .foregroundStyle(Nucleus.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            } else if failed {
                NucleusEmptyState("externaldrive.badge.xmark", title: "Can't reach your media server", message: "Check that it's on and try again.")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .task {
            do { details = try await LocalAPI(host: host).details(id) } catch { failed = true }
        }
    }
}
