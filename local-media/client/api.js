const BASE = '/api/watchlist/x/local-media'

// Throws an Error with the server's `code` (e.g. 'not_configured').
async function call(path, { method = 'GET', query, body } = {}) {
  const qs = query ? `?${new URLSearchParams(Object.entries(query).filter(([, v]) => v != null && v !== ''))}` : ''
  const res = await fetch(`${BASE}${path}${qs}`, {
    method,
    credentials: 'same-origin',
    headers: body ? { 'Content-Type': 'application/json' } : {},
    body: body ? JSON.stringify(body) : undefined,
  })
  const data = await res.json().catch(() => null)
  if (!res.ok) throw Object.assign(new Error(data?.error || `HTTP ${res.status}`), { code: data?.code })
  return data
}

export const getTitles = () => call('/titles')
export const getTitle = (id) => call(`/titles/${id}`)
export const findTitle = ({ type, tmdbId, title, year }) => call('/match', { query: { type, tmdbId, title, year } })
export const startPlayback = (id, episode, tracks) =>
  call(`/titles/${id}/play`, { method: 'POST', body: { season: episode?.season, episode: episode?.episode, tracks } })
export const posterUrl = (t) => (t.poster ? `${BASE}/titles/${t.id}/poster?v=${t.poster}` : '')

// Admin only.
export const getStatus = () => call('/admin')
export const saveServer = (server) => call('/admin', { method: 'PUT', body: server })
export const removeServer = () => call('/admin', { method: 'DELETE' })
export const browseFolders = (path) => call('/browse', { query: { path } })
export const addFolder = (folder) => call('/folders', { method: 'POST', body: folder })
export const removeFolder = ({ type, path }) => call('/folders', { method: 'DELETE', query: { type, path } })
export const scanLibrary = () => call('/scan', { method: 'POST' })
