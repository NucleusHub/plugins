import NucleusUI
import SwiftUI
import UIKit
import WatchlistPluginKit

/// The Local tab: every movie and show on the server, in the watchlist or not.
struct LocalTabView: View {
    let host: any WatchlistHost
    @State private var library = LocalLibrary.shared
    @State private var filter: LocalFilter = .all
    @AppStorage("localMedia.sort") private var sort: LocalSort = .title

    var body: some View {
        ScrollView {
            if library.offline, library.titles.isEmpty {
                NucleusEmptyState("externaldrive.badge.xmark", title: "Can't reach your media server", message: "Check that it's on, then pull to try again.")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else if !library.loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            } else if library.titles.isEmpty {
                NucleusEmptyState("externaldrive", title: "Nothing here yet", message: "Movies and shows you add to your media server show up here.")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else {
                HStack(spacing: 10) {
                    NucleusSegmented(selection: $filter, items: [(.all, "All"), (.movies, "Movies"), (.shows, "Shows")], fill: true)
                    Menu {
                        Picker("Sort by", selection: $sort) {
                            Text("Title").tag(LocalSort.title)
                            Text("Recently added").tag(LocalSort.added)
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Nucleus.glyph)
                            .frame(width: 40, height: 40)
                            .nucleusGlass(in: Circle(), interactive: true)
                    }
                    .accessibilityLabel("Sort")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                LocalGrid(titles: library.titles.browse(filter, sort: sort), host: host)
            }
        }
        .refreshable { await library.refresh(host) }
    }
}

/// What the search bar finds while the Local tab is open.
struct LocalSearchView: View {
    let query: String
    let host: any WatchlistHost
    @State private var library = LocalLibrary.shared

    var body: some View {
        let found = library.titles.browse(query: query)
        ScrollView {
            if found.isEmpty {
                NucleusEmptyState("magnifyingglass", title: "Not on your server", message: "No movie or show there matches that.")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else {
                LocalGrid(titles: found, host: host).padding(.top, 8)
            }
        }
    }
}

struct LocalGrid: View {
    let titles: [LocalTitle]
    let host: any WatchlistHost

    var body: some View {
        let index = LibraryIndex(host.library)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 16) {
            ForEach(titles) { title in LocalCard(title: title, itemID: index.match(title)?.id, host: host) }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }
}

/// A poster that opens the title's page, with a button that plays it right away.
struct LocalCard: View {
    let title: LocalTitle
    let itemID: String?
    let host: any WatchlistHost

    var body: some View {
        SwipeSafeButton(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                ServerPoster(id: title.id, tag: title.poster, host: host)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .overlay(alignment: .topTrailing) { if itemID != nil { LibraryBadge().padding(6) } }
                Text(verbatim: title.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Nucleus.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let year = title.year {
                    Text(verbatim: String(year)).font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NucleusPressStyle(scale: 0.97))
        .overlay(alignment: .top) {
            // Sits on the poster's corner without being part of the button under it.
            Color.clear.aspectRatio(2 / 3, contentMode: .fit).allowsHitTesting(false)
                .overlay(alignment: .bottomTrailing) {
                    SwipeSafeButton(action: play) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Nucleus.primaryGradient))
                            .contentShape(Circle())
                    }
                    .buttonStyle(NucleusPressStyle(scale: 0.85))
                    .accessibilityLabel(Text("Play \(title.title)"))
                    .padding(6)
                }
        }
    }

    private func play() {
        Haptics.tap()
        LocalPlayer.shared.play(Playable(id: title.id, title: title.title, isShow: title.kind == .show, episodes: nil, itemID: itemID), host: host)
    }

    private func open() {
        if let itemID {
            host.open(.item(itemID))
        } else if let tmdbID = title.tmdbId, host.hasTMDbKey {
            host.open(.title(title.kind, tmdbID))
        } else {
            host.open(.page(id: LocalTitlePage.id, argument: title.id))
        }
    }
}

/// A poster from the server, which only shows pictures to someone signed in.
struct ServerPoster: View {
    let id: String
    let tag: String?
    let host: any WatchlistHost
    var cornerRadius: CGFloat = 14
    @State private var image: UIImage?

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        return cache
    }()

    private var key: String { "\(id):\(tag ?? "")" }

    var body: some View {
        Group {
            if let image = image ?? Self.cache.object(forKey: key as NSString) {
                Color.clear
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                TitlePoster(url: nil, cornerRadius: cornerRadius)
            }
        }
        .task(id: key) {
            guard tag != nil, Self.cache.object(forKey: key as NSString) == nil,
                  let data = try? await LocalAPI(host: host).poster(id),
                  let loaded = await UIImage(data: data)?.byPreparingForDisplay() else { return }
            Self.cache.setObject(loaded, forKey: key as NSString)
            image = loaded
        }
    }
}
