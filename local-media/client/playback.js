// Saved time for a local file is kept under the app's own link to the title, so other clients can still open it.
export function localPlayUrl(origin, itemId, ep) {
  return `${origin}/watchlist/?item=${itemId}&play=${ep ? `s${ep.season}e${ep.episode}` : 'movie'}`
}

// { season, episode } for an episode, {} for a movie, null for anything else.
export function parsePlay(value) {
  if (value === 'movie') return {}
  const m = /^s(\d+)e(\d+)$/.exec(value ?? '')
  return m ? { season: Number(m[1]), episode: Number(m[2]) } : null
}

export function parseLocalUrl(url) {
  try {
    const u = new URL(url)
    return u.pathname === '/watchlist/' && u.searchParams.has('item') ? parsePlay(u.searchParams.get('play')) : null
  } catch {
    return null
  }
}

export const sameEpisode = (a, b) => a?.season === b?.season && a?.episode === b?.episode

// Where playing a show picks up: the saved episode, else the first unwatched one, else the start.
// `item` is null for a title that isn't in the watchlist.
export function episodeToPlay(item, episodes) {
  if (!episodes?.length) return null
  const saved = parseLocalUrl(item?.playback?.url)
  const resumed = saved && episodes.find((e) => sameEpisode(e, saved))
  if (resumed) return resumed
  const watched = (n) => item?.seasonProgress?.find((s) => s.seasonNumber === n)?.watched || 0
  return episodes.find((e) => e.season > 0 && e.episode > watched(e.season)) ?? episodes[0]
}

export function episodeAfter(ep, episodes) {
  const i = episodes?.findIndex((e) => sameEpisode(e, ep)) ?? -1
  return i === -1 ? null : episodes[i + 1] ?? null
}

// The same moment in another version of a film: a Czech TV copy runs 4% faster than the original.
export const samePlace = (position, from, to) => (from > 0 && to > 0 && Math.abs(from - to) / from < 0.1 ? (position * to) / from : position)

// Tracks as menu rows; the details only show when the language alone doesn't tell two apart.
export function trackRows(tracks, { locale, unknown }) {
  const name = (t) => {
    if (!t.language) return t.version || t.title || unknown
    const label = new Intl.DisplayNames(locale, { type: 'language' }).of(t.language)
    return label.charAt(0).toLocaleUpperCase(locale) + label.slice(1)
  }
  const names = tracks.map(name)
  return tracks.map((track, i) => {
    const alone = names.indexOf(names[i]) === names.lastIndexOf(names[i])
    const detail = alone ? '' : [track.version, track.title].filter((d) => d && d !== names[i]).join(' · ')
    return { track, label: names[i], detail }
  })
}

// Seconds to resume from when the saved time belongs to this file; the last moments start over.
export function resumeAt(item, ep, duration) {
  const p = item?.playback
  const saved = parseLocalUrl(p?.url)
  if (!saved || !sameEpisode(saved, ep ?? {})) return 0
  return p.position < p.duration * 0.95 ? samePlace(p.position, p.duration, duration) : 0
}

export function clock(seconds) {
  const s = Math.max(0, Math.floor(seconds || 0))
  const mm = String(Math.floor((s % 3600) / 60)).padStart(s >= 3600 ? 2 : 1, '0')
  const ss = String(s % 60).padStart(2, '0')
  return s >= 3600 ? `${Math.floor(s / 3600)}:${mm}:${ss}` : `${mm}:${ss}`
}
