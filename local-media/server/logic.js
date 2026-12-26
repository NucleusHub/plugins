// Pure parts of the Jellyfin link: matching titles, reading episodes and keeping its API key out of playlists.

const lower = (o) => Object.fromEntries(Object.entries(o ?? {}).map(([k, v]) => [k.toLowerCase(), v]))

export const normalizeTitle = (s) =>
  String(s ?? '').normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '')

export function normalizeUrl(value) {
  let url
  try {
    url = new URL(String(value ?? '').trim())
  } catch {
    return null
  }
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) return null
  return (url.origin + url.pathname).replace(/\/+$/, '')
}

export function toLibrary(items) {
  return (items ?? []).map((i) => ({
    id: i.Id,
    type: i.Type === 'Series' ? 'show' : 'movie',
    title: i.Name ?? '',
    originalTitle: i.OriginalTitle ?? '',
    year: i.ProductionYear ?? null,
    tmdbId: Number(lower(i.ProviderIds).tmdb) || null,
    path: i.Path ?? '',
    poster: i.ImageTags?.Primary ?? null,
    added: i.DateCreated ?? null,
  }))
}

// TMDb id first; the title only counts when one side has no id, so remakes don't mix.
export function findMatch(item, library) {
  const sameType = library.filter((l) => l.type === item.type)
  if (item.tmdbId) {
    const hit = sameType.find((l) => l.tmdbId === item.tmdbId)
    if (hit) return hit
  }
  const title = normalizeTitle(item.title)
  if (!title) return null
  return sameType.find((l) =>
    !(l.tmdbId && item.tmdbId)
    && (normalizeTitle(l.title) === title || normalizeTitle(l.originalTitle) === title)
    && (!l.year || !item.year || Math.abs(l.year - item.year) <= 1)) ?? null
}

const seconds = (ticks) => Math.round((ticks ?? 0) / 1e7)

// Only episodes with a file; specials (season 0) go last.
export function toEpisodes(items) {
  return (items ?? [])
    .filter((e) => e.LocationType !== 'Virtual' && Number.isInteger(e.ParentIndexNumber) && Number.isInteger(e.IndexNumber))
    .map((e) => ({ id: e.Id, season: e.ParentIndexNumber, episode: e.IndexNumber, title: e.Name ?? '', duration: seconds(e.RunTimeTicks) }))
    .sort((a, b) => (a.season || Infinity) - (b.season || Infinity) || a.episode - b.episode)
}

const parts = (p) => String(p ?? '').split(/[\\/]+/).filter(Boolean)

// Jellyfin would list the same files twice if one location sits inside another.
export function pathsOverlap(a, b) {
  const [x, y] = [parts(a), parts(b)].sort((m, n) => m.length - n.length)
  return x.every((seg, i) => seg === y[i])
}

// 'cze', 'ces' and 'cs' are all 'cs'; null when the file doesn't say.
export function languageOf(code) {
  try {
    const [tag] = Intl.getCanonicalLocales(typeof code === 'string' ? code : 'und')
    return ['und', 'mis', 'mul', 'zxx'].includes(tag) ? null : tag
  } catch {
    return null
  }
}

// Every file of a title (Jellyfin keeps "Film - CZ.mkv" and "Film - EN.mkv" as versions of one film) with its tracks.
export function toVersions(sources) {
  return (sources ?? []).map((s) => {
    const streams = (type) => (s.MediaStreams ?? []).filter((m) => m.Type === type)
    const track = (m) => ({ index: m.Index, language: languageOf(m.Language), title: m.Title ?? '' })
    return {
      id: s.Id,
      name: s.Name ?? '',
      audio: streams('Audio').map((m) => ({ ...track(m), channels: m.Channels ?? null, isDefault: m.Index === s.DefaultAudioStreamIndex })),
      // Subtitles that are pictures (Blu-ray, DVD) can only be drawn into the video.
      // Many files only say "forced" in the track's name.
      subtitles: streams('Subtitle').map((m) => ({ ...track(m), forced: !!m.IsForced || /\bforced\b/i.test(m.Title ?? ''), burn: !m.IsTextSubtitleStream })),
    }
  })
}

const sameLanguage = (a, b) => !!a && !!b && a.split('-')[0] === b.split('-')[0]
const isIndex = (n) => Number.isInteger(n) && n >= 0

// What to play: the tracks asked for by number, else by language, else the first file's own audio and no subtitles.
export function pickTracks(versions, { source, audio, subtitle, languages } = {}) {
  const all = versions.flatMap((version) => version.audio.map((track) => ({ version, track })))
  const inOrder = [...all.filter((a) => a.track.isDefault), ...all]
  const chosen = all.find((a) => a.version.id === source && a.track.index === audio)
    ?? inOrder.find((a) => sameLanguage(a.track.language, languages?.audio))
    ?? inOrder.find((a) => a.version === versions[0])
  const version = chosen?.version ?? versions.find((v) => v.id === source) ?? versions[0]
  const inLanguage = version.subtitles.filter((s) => sameLanguage(s.language, languages?.subtitles))
  const subtitles = isIndex(subtitle)
    ? version.subtitles.find((s) => s.index === subtitle)
    // Drawing pictures into the video is heavy, so that's never picked by itself.
    : subtitle === undefined ? inLanguage.find((s) => !s.forced && !s.burn) : null
  return { version, audio: chosen?.track ?? null, subtitles: subtitles ?? null }
}

export const HLS_FILE = /^(master\.m3u8|main\.m3u8|hls1\/main\/(\d+\.ts|(-1|\d+)\.mp4))$/
const SEGMENT_PARAMS = ['runtimeTicks', 'actualSegmentLengthTicks']

export function segmentParams(query) {
  const out = new URLSearchParams()
  for (const key of SEGMENT_PARAMS) {
    if (/^\d+$/.test(query?.[key] ?? '')) out.set(key, query[key])
  }
  return out
}

function cleanUri(uri) {
  const [path, query] = uri.split('?')
  const kept = segmentParams(Object.fromEntries(new URLSearchParams(query)))
  return kept.size ? `${path}?${kept}` : path
}

// Jellyfin repeats the API key in every URI; the proxy adds the query back from the signed token.
export function rewritePlaylist(text) {
  return text.split(/\r?\n/).map((line) => {
    if (!line || line.startsWith('#')) return line.replace(/URI="([^"]*)"/g, (_, uri) => `URI="${cleanUri(uri)}"`)
    return cleanUri(line)
  }).join('\n')
}

export function transcodeQuery(transcodingUrl) {
  const query = new URLSearchParams(String(transcodingUrl).split('?')[1] ?? '')
  for (const key of [...query.keys()]) {
    if (['apikey', 'api_key'].includes(key.toLowerCase())) query.delete(key)
  }
  return query.toString()
}

// What every current browser and iOS can play as is; anything else Jellyfin converts to HLS.
export const DEVICE_PROFILE = {
  MaxStreamingBitrate: 40_000_000,
  DirectPlayProfiles: [{ Type: 'Video', Container: 'mp4,m4v', VideoCodec: 'h264', AudioCodec: 'aac,mp3' }],
  TranscodingProfiles: [{
    Type: 'Video', Container: 'ts', Protocol: 'hls', VideoCodec: 'h264', AudioCodec: 'aac',
    Context: 'Streaming', MaxAudioChannels: '2', BreakOnNonKeyFrames: true,
  }],
  CodecProfiles: [
    { Type: 'Video', Codec: 'h264', Conditions: [{ Condition: 'LessThanEqual', Property: 'VideoBitDepth', Value: '8', IsRequired: false }] },
    // Players only play a file's first audio track; another one has to be repackaged as the only one.
    { Type: 'VideoAudio', Conditions: [{ Condition: 'Equals', Property: 'IsSecondaryAudio', Value: 'false', IsRequired: false }] },
  ],
  SubtitleProfiles: [],
}

// Apple's own player also takes HEVC and Dolby audio, which spares a small server the heaviest conversions.
export const APPLE_PROFILE = {
  MaxStreamingBitrate: 120_000_000,
  DirectPlayProfiles: [{ Type: 'Video', Container: 'mp4,m4v,mov', VideoCodec: 'h264,hevc', AudioCodec: 'aac,mp3,ac3,eac3' }],
  TranscodingProfiles: [{
    Type: 'Video', Container: 'mp4', Protocol: 'hls', VideoCodec: 'hevc,h264', AudioCodec: 'aac,ac3,eac3',
    Context: 'Streaming', MaxAudioChannels: '6', MinSegments: 2, BreakOnNonKeyFrames: true,
  }],
  CodecProfiles: [
    ...DEVICE_PROFILE.CodecProfiles,
    // Apple refuses HEVC files tagged hev1; repackaging changes the tag.
    { Type: 'Video', Codec: 'hevc', Conditions: [{ Condition: 'EqualsAny', Property: 'VideoCodecTag', Value: 'hvc1|dvh1', IsRequired: false }] },
  ],
  SubtitleProfiles: [],
}
