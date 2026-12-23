import NucleusPlugins
import SwiftUI
import WatchlistPluginKit

/// Local Media: plays movies and shows from the Jellyfin server connected on the web.
public struct LocalMediaPlugin: Plugin {
    static let id = "local-media"
    public let manifest: PluginManifest

    public init() {
        manifest = (try? PluginManifest.load(from: Bundle.module)) ?? PluginManifest(
            id: Self.id, name: "Local Media", version: "1.0.0", target: ["watchlist"]
        )
    }

    public func register(with registrar: PluginRegistrar) {
        registrar.contribute(to: .homeTabs, id: Self.id, LocalTab() as any PluginTab)
        registrar.contribute(to: .playSections, id: Self.id, LocalPlaySection() as any ItemSection)
        registrar.contribute(to: .pages, id: LocalTitlePage.id, LocalTitlePage() as any PluginPage)
    }
}

struct LocalTab: PluginTab {
    var title: String { "Library" }

    @MainActor
    func view(host: any WatchlistHost) -> AnyView { AnyView(LocalTabView(host: host)) }

    @MainActor
    func isAvailable(host: any WatchlistHost) -> Bool { host.serverURL != nil && LocalLibrary.shared.isAvailable }

    @MainActor
    func refresh(host: any WatchlistHost) async { await LocalLibrary.shared.refresh(host) }

    @MainActor
    func search(_ query: String, host: any WatchlistHost) -> AnyView? { AnyView(LocalSearchView(query: query, host: host)) }
}

struct LocalPlaySection: ItemSection {
    var id: String { LocalMediaPlugin.id }

    @MainActor
    func view(_ context: ItemSectionContext) -> AnyView { AnyView(TitlePlayView(context: context)) }
}

/// A title on the server that has no page of its own in the app; the argument is its id there.
struct LocalTitlePage: PluginPage {
    static let id = "local-title"

    @MainActor
    func view(argument: String, host: any WatchlistHost) -> AnyView { AnyView(LocalTitleView(id: argument, host: host)) }
}
