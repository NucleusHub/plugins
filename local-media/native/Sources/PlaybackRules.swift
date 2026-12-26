import Foundation
import WatchlistPluginKit

/// What to play and from where; the same rules as `client/playback.js`.
enum PlaybackRules {
    /// Past this much of a file it counts as watched.
    static let finished = 0.95

    /// Where a show picks up: the saved episode, else the first unwatched one, else the start.
    static func episodeToPlay(_ progress: PluginProgress?, _ episodes: [LocalEpisode]?) -> LocalEpisode? {
        guard let episodes, !episodes.isEmpty else { return nil }
        if progress?.resume != nil, let saved = episodes.first(where: { $0.id == progress?.episode }) { return saved }
        return episodes.first { $0.season > 0 && $0.episode > (progress?.watched[$0.season] ?? 0) } ?? episodes[0]
    }

    static func episodeAfter(_ episode: LocalEpisode?, _ episodes: [LocalEpisode]?) -> LocalEpisode? {
        guard let episodes, let i = episodes.firstIndex(where: { $0.id == episode?.id }), i + 1 < episodes.count else { return nil }
        return episodes[i + 1]
    }

    /// Seconds to resume from when the saved time belongs to this file; the last moments start over.
    static func resumeAt(_ progress: PluginProgress?, _ episode: LocalEpisode?, duration: Double = 0) -> Double {
        guard let resume = progress?.resume, progress?.episode == episode?.id, resume.position < resume.duration * finished else { return 0 }
        return samePlace(resume.position, from: resume.duration, to: duration)
    }

    /// The same moment in another version of a film: a Czech TV copy runs 4% faster than the original.
    static func samePlace(_ position: Double, from: Double, to: Double) -> Double {
        from > 0 && to > 0 && abs(from - to) / from < 0.1 ? position * to / from : position
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
