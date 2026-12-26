import test from 'node:test'
import assert from 'node:assert/strict'
import { localPlayUrl, parseLocalUrl, episodeToPlay, episodeAfter, resumeAt, clock, samePlace, trackRows } from './playback.js'
import { watchlistIndex, browse } from './library.js'

const episodes = [{ season: 1, episode: 1 }, { season: 1, episode: 2 }, { season: 2, episode: 1 }, { season: 0, episode: 1 }]
const url = (ep) => localPlayUrl('https://host', 'abc', ep)

test('a saved local link round-trips; other links are ignored', () => {
  assert.deepEqual(parseLocalUrl(url({ season: 2, episode: 10 })), { season: 2, episode: 10 })
  assert.deepEqual(parseLocalUrl(url(null)), {})
  assert.equal(parseLocalUrl('https://netflix.com/watch/1'), null)
  assert.equal(parseLocalUrl(undefined), null)
})

test('a show picks up at the saved episode, then the first unwatched one', () => {
  const seasonProgress = [{ seasonNumber: 1, watched: 2 }]
  assert.deepEqual(episodeToPlay({ seasonProgress }, episodes), episodes[2])
  assert.deepEqual(episodeToPlay({ seasonProgress, playback: { url: url(episodes[1]) } }, episodes), episodes[1])
  assert.deepEqual(episodeToPlay({ seasonProgress: [{ seasonNumber: 1, watched: 2 }, { seasonNumber: 2, watched: 1 }] }, episodes), episodes[0])
  assert.deepEqual(episodeToPlay(null, episodes), episodes[0])
  assert.equal(episodeToPlay(null, null), null)
})

test('next episode and resume time', () => {
  assert.deepEqual(episodeAfter(episodes[1], episodes), episodes[2])
  assert.equal(episodeAfter(episodes[3], episodes), null)
  assert.equal(episodeAfter(null, null), null)
  const item = { playback: { url: url(episodes[0]), position: 60, duration: 100 } }
  assert.equal(resumeAt(item, episodes[0]), 60)
  assert.equal(resumeAt(item, episodes[1]), 0)
  assert.equal(resumeAt({ playback: { ...item.playback, position: 97 } }, episodes[0]), 0)
  assert.equal(resumeAt(null, null), 0)
  assert.equal(clock(3725), '1:02:05')
  assert.equal(clock(65), '1:05')
})

test('titles pair with the watchlist by TMDb id, and by name only when one side has no id', () => {
  const items = [{ _id: 'a', type: 'movie', title: 'Dune', tmdbId: 438631 }, { _id: 'b', type: 'movie', title: 'Pelíšky' }]
  const find = watchlistIndex(items)
  assert.equal(find({ type: 'movie', title: 'Duna', tmdbId: 438631 })._id, 'a')
  assert.equal(find({ type: 'movie', title: 'Dune', tmdbId: 841 }), null)
  assert.equal(find({ type: 'movie', title: 'Dune', tmdbId: null })._id, 'a')
  assert.equal(find({ type: 'movie', title: 'Cosy Dens', originalTitle: 'Pelisky', tmdbId: 15387 })._id, 'b')
  assert.equal(find({ type: 'show', title: 'Dune', tmdbId: null }), null)
})

test('browsing filters by type, searches both titles and sorts', () => {
  const titles = [
    { type: 'movie', title: 'Saw 10', originalTitle: '', added: '2024-01-01' },
    { type: 'movie', title: 'Saw 2', originalTitle: '', added: '2025-01-01' },
    { type: 'movie', title: 'Cosy Dens', originalTitle: 'Pelíšky', added: null },
    { type: 'show', title: 'Loki', originalTitle: 'Loki', added: '2023-01-01' },
  ]
  const names = (o) => browse(titles, o).map((t) => t.title)
  assert.deepEqual(names(), ['Cosy Dens', 'Loki', 'Saw 2', 'Saw 10'])
  assert.deepEqual(names({ type: 'show' }), ['Loki'])
  assert.deepEqual(names({ query: ' pelisky ' }), ['Cosy Dens'])
  assert.deepEqual(names({ sort: 'added' }), ['Saw 2', 'Saw 10', 'Loki', 'Cosy Dens'])
})

test('keeps the moment when switching between versions of different speed', () => {
  assert.equal(samePlace(3795, 7590, 7280), 3640)
  // Not the same cut at all, so the clock is the better guess.
  assert.equal(samePlace(100, 1000, 7280), 100)
  assert.equal(samePlace(100, 0, 7280), 100)
})

test('names tracks by language and adds details only to tell two apart', () => {
  const rows = trackRows([
    { language: 'cs', title: '224kbps', version: 'CZ' }, { language: 'en', title: '', version: 'EN' },
    { language: 'en', title: 'Commentary', version: 'EN' }, { language: null, title: '', version: '' },
  ], { locale: 'en-US', unknown: '?' })
  assert.deepEqual(rows.map((r) => [r.label, r.detail]), [['Czech', ''], ['English', 'EN'], ['English', 'EN · Commentary'], ['?', '']])
})
