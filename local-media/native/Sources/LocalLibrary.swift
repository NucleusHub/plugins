import Foundation
import NucleusPlugins
import Observation
import WatchlistPluginKit

/// Everything on the server, shared by the tab and its search.
@MainActor
@Observable
final class LocalLibrary {
    static let shared = LocalLibrary()

    private(set) var titles: [LocalTitle] = []
    private(set) var loaded = false
    private(set) var offline = false
    /// Whether a media server is connected; remembered so the tab is there as soon as the app opens.
    private(set) var isAvailable: Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var server: URL?
    private static let key = "localMedia.available"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isAvailable = defaults.bool(forKey: Self.key)
    }

    func refresh(_ host: any WatchlistHost) async {
        if server != host.serverURL {
            server = host.serverURL
            titles = []
            loaded = false
        }
        guard server != nil else { return setAvailable(false) }
        do {
            take(try await LocalAPI(host: host).titles())
        } catch {
            guard !Task.isCancelled else { return }
            failed(error)
        }
    }

    func take(_ found: [LocalTitle]) {
        titles = found
        loaded = true
        offline = false
        setAvailable(true)
    }

    /// 404: the server doesn't have the plugin, or no media server is connected. Anything else may pass.
    func failed(_ error: Error) {
        if let error = error as? PluginServerError, error.status == 404 {
            titles = []
            loaded = false
            setAvailable(false)
        } else {
            offline = true
            if (error as? PluginServerError)?.code != nil { setAvailable(true) }
        }
    }

    private func setAvailable(_ available: Bool) {
        guard isAvailable != available else { return }
        isAvailable = available
        defaults.set(available, forKey: Self.key)
    }
}

enum LocalSort: String, CaseIterable {
    case title, added
}

enum LocalFilter: Hashable {
    case all, movies, shows
}

extension [LocalTitle] {
    func browse(_ filter: LocalFilter = .all, query: String = "", sort: LocalSort = .title) -> [LocalTitle] {
        let q = query.trimmingCharacters(in: .whitespaces).folded
        let found = self.filter { t in
            (filter == .all || (filter == .movies) == (t.kind == .movie))
                && (q.isEmpty || t.title.folded.contains(q) || (t.originalTitle ?? "").folded.contains(q))
        }
        return found.sorted { a, b in
            if sort == .added, a.added != b.added { return (a.added ?? "") > (b.added ?? "") }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}

/// Pairs titles on the server with the watchlist.
struct LibraryIndex {
    private var byID: [String: PluginLibraryTitle] = [:]
    private var byName: [String: PluginLibraryTitle] = [:]

    init(_ library: [PluginLibraryTitle]) {
        for t in library {
            if let id = t.tmdbID { byID["\(t.kind.rawValue):\(id)"] = t }
            byName["\(t.kind.rawValue):\(t.title.folded)"] = t
        }
    }

    func match(_ t: LocalTitle) -> PluginLibraryTitle? {
        if let id = t.tmdbId, let hit = byID["\(t.type):\(id)"] { return hit }
        guard let named = byName["\(t.type):\(t.title.folded)"] ?? t.originalTitle.flatMap({ byName["\(t.type):\($0.folded)"] }) else { return nil }
        // Two different TMDb ids are two different titles, even with the same name.
        return t.tmdbId != nil && named.tmdbID != nil ? nil : named
    }
}

extension String {
    var folded: String { folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
}
