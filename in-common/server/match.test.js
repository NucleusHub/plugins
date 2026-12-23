import test from 'node:test'
import assert from 'node:assert/strict'
import { watchlistQueryKeys, watchlistRowKeys } from './match.js'

const same = (mine, theirs) => {
  const keys = new Set(watchlistRowKeys(theirs))
  return watchlistQueryKeys(mine).some((k) => keys.has(k))
}
const dune = { title: 'Dune', type: 'movie', tmdbId: 438631 }

test('titles match by TMDb id within a type, by name only when an id is missing', () => {
  assert.equal(same(dune, { ...dune, title: 'Duna' }), true)
  assert.equal(same(dune, { title: 'Dune', type: 'movie', tmdbId: 841 }), false)
  assert.equal(same(dune, { ...dune, title: 'x', type: 'show' }), false)
  assert.equal(same(dune, { title: 'Dune', type: 'movie' }), true)
  assert.equal(same({ title: 'Dune', type: 'movie' }, dune), true)
  assert.equal(same({ title: 'Dune', type: 'show' }, dune), false)
})
