import test from 'node:test'
import assert from 'node:assert/strict'
import { lookup } from './useInCommon.js'

// Answers like the server, which reads only the first 500 items of a request.
function server(t, { fail = 0 } = {}) {
  const sizes = []
  t.mock.method(globalThis, 'fetch', async (_url, { body }) => {
    const { items } = JSON.parse(body)
    sizes.push(items.length)
    if (sizes.length <= fail) return { ok: false }
    return { ok: true, json: async () => ({ matches: Object.fromEntries(items.slice(0, 500).map((i) => [i.key, ['anna']])) }) }
  })
  return sizes
}

test('a large library is asked about in pieces the server accepts', async (t) => {
  const sizes = server(t)
  const found = await Promise.all(Array.from({ length: 1200 }, (_, i) => lookup('watchlist', { key: `big${i}` })))
  assert.deepEqual(sizes, [500, 500, 200])
  assert.equal(found.filter((p) => p.length).length, 1200)
})

test('a failed request is asked again instead of being remembered as no match', async (t) => {
  const sizes = server(t, { fail: 1 })
  assert.deepEqual(await lookup('shelf', { key: 'a' }), [])
  assert.deepEqual(await lookup('shelf', { key: 'a' }), ['anna'])
  assert.equal(sizes.length, 2)
})
