import test from 'node:test'
import assert from 'node:assert/strict'
import {
  normalizeUrl, toLibrary, findMatch, toEpisodes, pathsOverlap, rewritePlaylist, transcodeQuery, segmentParams, HLS_FILE, languageOf, toVersions, pickTracks,
} from './logic.js'

const library = toLibrary([
  { Id: 'loki', Type: 'Series', Name: 'Loki', ProductionYear: 2021, ProviderIds: { Tmdb: '84958' } },
  { Id: 'dune21', Type: 'Movie', Name: 'Dune', ProductionYear: 2021, ProviderIds: { Tmdb: '438631' } },
  { Id: 'home', Type: 'Movie', Name: 'Pelíšky', ProductionYear: 1999, ProviderIds: {} },
])

test('matches by TMDb id within the same type', () => {
  assert.equal(findMatch({ type: 'show', title: 'x', tmdbId: 84958 }, library).id, 'loki')
  assert.equal(findMatch({ type: 'movie', title: 'x', tmdbId: 84958 }, library), null)
})

test('falls back to the title only when an id is missing', () => {
  assert.equal(findMatch({ type: 'movie', title: 'pelisky', year: 1999, tmdbId: 5 }, library).id, 'home')
  assert.equal(findMatch({ type: 'movie', title: 'Dune', year: 1984, tmdbId: 841 }, library), null)
  assert.equal(findMatch({ type: 'movie', title: 'Dune', year: 1984, tmdbId: null }, library), null)
  assert.equal(findMatch({ type: 'movie', title: 'Dune', year: null, tmdbId: null }, library).id, 'dune21')
  assert.equal(findMatch({ type: 'movie', title: '!!!', tmdbId: null }, library), null)
})

test('lists playable episodes in order, specials last', () => {
  const ep = (s, e, extra) => ({ Id: `${s}-${e}`, ParentIndexNumber: s, IndexNumber: e, RunTimeTicks: 6e8, LocationType: 'FileSystem', ...extra })
  const out = toEpisodes([ep(0, 1), ep(2, 1), ep(1, 2), ep(1, 1), ep(1, 3, { LocationType: 'Virtual' }), ep(1, undefined)])
  assert.deepEqual(out.map((e) => e.id), ['1-1', '1-2', '2-1', '0-1'])
  assert.equal(out[0].duration, 60)
})

test('spots locations inside each other, not lookalikes', () => {
  assert.equal(pathsOverlap('/media/Shows', '/media/Shows/MCU'), true)
  assert.equal(pathsOverlap('/media/Shows/', '/media/Shows'), true)
  assert.equal(pathsOverlap('/media/Shows', '/media/Shows 2'), false)
  assert.equal(pathsOverlap('D:\\TV', 'D:\\TV\\MCU'), true)
})

test('accepts only plain http(s) server addresses', () => {
  assert.equal(normalizeUrl(' http://nas:8096/ '), 'http://nas:8096')
  assert.equal(normalizeUrl('https://x.test/jellyfin/?a=1'), 'https://x.test/jellyfin')
  for (const bad of ['nas:8096', 'file:///etc', 'http://u:p@nas', '', null]) assert.equal(normalizeUrl(bad), null)
})

test('playlists never carry the API key', () => {
  const out = rewritePlaylist('#EXTM3U\n#EXT-X-MAP:URI="hls1/main/-1.mp4?ApiKey=SECRET"\n#EXTINF:3,\nhls1/main/0.ts?DeviceId=a&ApiKey=SECRET&runtimeTicks=0&actualSegmentLengthTicks=30\n')
  assert.doesNotMatch(out, /SECRET|DeviceId/)
  assert.match(out, /^hls1\/main\/0\.ts\?runtimeTicks=0&actualSegmentLengthTicks=30$/m)
  assert.equal(transcodeQuery('/videos/1/master.m3u8?A=1&ApiKey=SECRET&api_key=SECRET'), 'A=1')
})

test('the proxy lets through only stream files and numeric segment params', () => {
  for (const good of ['hls1/main/12.ts', 'hls1/main/-1.mp4', 'hls1/main/12.mp4']) assert.ok(HLS_FILE.test(good))
  for (const bad of ['../Items', 'hls1/main/../../x.ts', 'main.m3u8/x', 'hls1/main/a.ts', 'hls1/main/-2.mp4']) assert.equal(HLS_FILE.test(bad), false)
  assert.equal(String(segmentParams({ runtimeTicks: '5', actualSegmentLengthTicks: '1&x=2', videoCodec: 'x' })), 'runtimeTicks=5')
})

const versions = toVersions([
  { Id: 'cz', Name: 'CZ', DefaultAudioStreamIndex: 1, MediaStreams: [{ Type: 'Video', Index: 0 }, { Type: 'Audio', Index: 1, Language: 'cze' }] },
  { Id: 'en', Name: 'EN', DefaultAudioStreamIndex: 2, MediaStreams: [
    { Type: 'Audio', Index: 1, Language: 'ger' }, { Type: 'Audio', Index: 2, Language: 'eng' },
    { Type: 'Subtitle', Index: 3, Language: 'cze', IsTextSubtitleStream: true, IsForced: true },
    { Type: 'Subtitle', Index: 4, Language: 'ces', IsTextSubtitleStream: true },
    { Type: 'Subtitle', Index: 5, Language: 'eng', IsTextSubtitleStream: false },
  ] },
])
const picked = (wanted) => { const p = pickTracks(versions, wanted); return [p.version.id, p.audio?.index ?? null, p.subtitles?.index ?? null] }

test('reads language codes of every kind', () => {
  for (const code of ['cze', 'ces', 'cs']) assert.equal(languageOf(code), 'cs')
  for (const none of ['und', '', null, undefined, 'x!', {}]) assert.equal(languageOf(none), null)
})

test('picks tracks by number, then language, then the default', () => {
  assert.deepEqual(picked(), ['cz', 1, null])
  assert.deepEqual(picked({ languages: { audio: 'en', subtitles: 'cs' } }), ['en', 2, 4])
  assert.deepEqual(picked({ source: 'en', audio: 1, subtitle: null, languages: { subtitles: 'cs' } }), ['en', 1, null])
  assert.deepEqual(picked({ source: 'en', audio: 2, subtitle: 5 }), ['en', 2, 5])
  // Picture subtitles only when asked for; a language nobody has changes nothing.
  assert.deepEqual(picked({ languages: { audio: 'en', subtitles: 'en' } }), ['en', 2, null])
  assert.deepEqual(picked({ languages: { audio: 'fr' } }), ['cz', 1, null])
  assert.equal(pickTracks(toVersions([{ Id: 'silent', MediaStreams: [] }])).audio, null)
})
