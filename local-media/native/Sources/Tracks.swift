import Foundation

/// The audio tracks and subtitles of what's playing. Audio covers every version of a film; subtitles belong to the one playing.
struct LocalTracks: Decodable, Equatable, Sendable {
    struct Audio: Decodable, Equatable, Sendable {
        let source: String
        let index: Int
        let language: String?
        let title: String?
        let version: String?
    }

    struct Subtitle: Decodable, Equatable, Sendable {
        let index: Int
        let language: String?
        let title: String?
        let forced: Bool
        /// Pictures, which the server has to draw into the video.
        let burn: Bool
    }

    struct Selection: Codable, Equatable, Sendable {
        var source: String
        var audio: Int?
        var subtitle: Int?

        /// "Off" has to be said: a missing number means "pick for me".
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(source, forKey: .source)
            try c.encodeIfPresent(audio, forKey: .audio)
            try c.encode(subtitle, forKey: .subtitle)
        }
    }

    let audio: [Audio]
    let subtitles: [Subtitle]
    var selected: Selection

    var hasChoice: Bool { audio.count > 1 || !subtitles.isEmpty }
    func subtitle(_ index: Int?) -> Subtitle? { subtitles.first { $0.index == index } }
    func isPlaying(_ track: Audio) -> Bool { track.source == selected.source && track.index == selected.audio }
}

/// Languages picked last time, used for whatever plays next.
struct TrackLanguages: Codable, Equatable, Sendable {
    var audio: String?
    var subtitles: String?

    private static let key = "localMedia.languages"

    static func load(_ defaults: UserDefaults = .standard) -> TrackLanguages {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    func save(_ defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Exact tracks, or just the languages to look for.
enum TrackRequest: Encodable, Equatable, Sendable {
    case languages(TrackLanguages)
    case exact(LocalTracks.Selection)
    /// Another version of a film: its audio track, with subtitles by language because they differ between versions.
    case version(source: String, audio: Int, TrackLanguages)

    private enum Keys: String, CodingKey { case source, audio, languages }

    func encode(to encoder: any Encoder) throws {
        if case .exact(let selection) = self { return try selection.encode(to: encoder) }
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .languages(let languages): try c.encode(languages, forKey: .languages)
        case .version(let source, let audio, let languages):
            try c.encode(source, forKey: .source)
            try c.encode(audio, forKey: .audio)
            try c.encode(languages, forKey: .languages)
        case .exact: break
        }
    }
}

struct TrackRow: Equatable {
    let label: String
    let detail: String

    /// Named by language; the details only show when that alone doesn't tell two apart.
    static func rows(_ tracks: [(language: String?, title: String?, version: String?)], locale: Locale = .current) -> [TrackRow] {
        let names = tracks.map { track -> String in
            if let language = track.language, let name = locale.localizedString(forIdentifier: language) {
                return name.prefix(1).uppercased(with: locale) + name.dropFirst()
            }
            return [track.version, track.title].compactMap { $0 }.first { !$0.isEmpty } ?? String(localized: "Unknown language")
        }
        return zip(tracks, names).map { track, name in
            let alone = names.filter { $0 == name }.count == 1
            let details = [track.version, track.title].compactMap { $0 }.filter { !$0.isEmpty && $0 != name }
            return TrackRow(label: name, detail: alone ? "" : details.joined(separator: " · "))
        }
    }
}

/// Lines of a WebVTT file and when they show.
struct Captions: Equatable, Sendable {
    struct Cue: Equatable, Sendable {
        let start: Double
        let end: Double
        let text: String
    }

    let cues: [Cue]

    init(vtt: String) {
        let blocks = vtt.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        cues = blocks.compactMap { block in
            let lines = block.split(separator: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[i].components(separatedBy: "-->")
            guard let start = Self.seconds(times[0]), let end = Self.seconds(times[1]) else { return nil }
            let text = Self.plain(lines[(i + 1)...].joined(separator: "\n"))
            return text.isEmpty ? nil : Cue(start: start, end: end, text: text)
        }
    }

    func text(at time: Double) -> String {
        cues.filter { $0.start <= time && time < $0.end }.map(\.text).joined(separator: "\n")
    }

    /// "00:01:02.345 position:50%" or "01:02.345".
    private static func seconds(_ value: String) -> Double? {
        guard let clock = value.split(separator: " ").first else { return nil }
        let parts = clock.split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }

    private static func plain(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "<[^>]*>|\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&lrm;", ""), ("&rlm;", ""), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: character)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
