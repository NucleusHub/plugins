import Foundation
import NucleusPlugins
import WatchlistPluginKit

/// A movie or show on the server.
struct LocalTitle: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let type: String
    let title: String
    let originalTitle: String?
    let year: Int?
    let tmdbId: Int?
    /// Changes with the picture; nil without one.
    let poster: String?
    let added: String?

    var kind: MediaKind { type == "movie" ? .movie : .show }
}

struct LocalEpisode: Decodable, Identifiable, Hashable, Sendable {
    let season: Int
    let episode: Int
    let title: String?
    let duration: Double?

    var id: PluginTitle.Episode { .init(season: season, episode: episode) }
}

struct LocalDetails: Decodable, Sendable {
    let title: String
    let year: Int?
    let type: String
    let poster: String?
    let overview: String?
    let episodes: [LocalEpisode]?
}

/// The answer to "is this title on the server?".
struct LocalMatch: Decodable, Hashable, Sendable {
    let available: Bool
    let id: String?
    let episodes: [LocalEpisode]?
}

struct LocalStream: Decodable, Sendable {
    /// A signed path on the server, good for half a day without signing in.
    let url: String
    let duration: Double?
}

/// The plugin's own routes on the person's server.
@MainActor
struct LocalAPI {
    let host: any WatchlistHost

    func titles() async throws -> [LocalTitle] { try await get("/titles") }
    func details(_ id: String) async throws -> LocalDetails { try await get("/titles/\(id)") }
    func poster(_ id: String) async throws -> Data { try await call("/titles/\(id)/poster") }

    func match(_ kind: MediaKind, tmdbID: Int?, title: String, year: Int?) async throws -> LocalMatch {
        var query = ["type": kind.rawValue, "title": title]
        if let tmdbID { query["tmdbId"] = String(tmdbID) }
        if let year { query["year"] = String(year) }
        return try await get("/match", query)
    }

    func play(_ id: String, _ episode: PluginTitle.Episode?) async throws -> LocalStream {
        struct Request: Encodable { let season: Int?, episode: Int?, player = "apple" }
        let body = try JSONEncoder().encode(Request(season: episode?.season, episode: episode?.episode))
        return try JSONDecoder().decode(LocalStream.self, from: await call("/titles/\(id)/play", method: "POST", body: body))
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self, from: await call(path, query: query))
    }

    private func call(_ path: String, method: String = "GET", query: [String: String] = [:], body: Data? = nil) async throws -> Data {
        try await host.server(LocalMediaPlugin.id, path, method: method, query: query, body: body)
    }
}
