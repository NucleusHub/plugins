import { Router } from 'express'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import jwt from 'jsonwebtoken'
import mongoose from 'mongoose'
import { loadJwtSecret, requireAuth } from '../../../core/server/auth.js'
import {
  JellyfinError, addFolder, browse, connect, disconnect, episodesOf, findLocal, getTitle, listTitles, loadConfig, openStream, overviewOf, preparePlayback,
  removeFolder, scan, status,
} from './jellyfin.js'
import { HLS_FILE, languageOf, normalizeUrl, rewritePlaylist, segmentParams } from './logic.js'

const TYPES = ['movie', 'show']
const STREAM_TTL = '12h'
const AUDIENCE = 'watchlist-stream'
const BASE = '/api/watchlist/x/local-media'

let secret = null
const streamSecret = async () => (secret ??= await loadJwtSecret(mongoose.connection.db))

const handle = (fn) => async (req, res) => {
  try {
    await fn(req, res)
  } catch (err) {
    if (res.headersSent) return res.destroy()
    if (err instanceof JellyfinError) return res.status(err.status).json({ error: err.message, code: err.code })
    res.status(500).json({ error: err.message })
  }
}

const router = Router()

async function readToken(req, kind) {
  try {
    const claims = jwt.verify(req.params.token, await streamSecret(), { audience: AUDIENCE, algorithms: ['HS256'] })
    return !kind || claims.kind === kind ? claims : null
  } catch {
    return null
  }
}

const PASS_HEADERS = ['content-type', 'content-length', 'content-range', 'accept-ranges']

async function forward(req, res, path, query, cache = 'private, no-store') {
  const abort = new AbortController()
  res.on('close', () => abort.abort())
  let upstream
  try {
    upstream = await openStream(path, query, { method: req.method, range: req.headers.range, signal: abort.signal })
  } catch (err) {
    if (abort.signal.aborted) return
    throw err instanceof JellyfinError ? err : new JellyfinError('unreachable')
  }
  res.status(upstream.status)
  // Without this nginx would spool the whole film to disk.
  res.set('X-Accel-Buffering', 'no').set('Cache-Control', upstream.ok ? cache : 'no-store')
  if (path.endsWith('.m3u8') && upstream.ok) {
    return res.type('application/vnd.apple.mpegurl').send(rewritePlaylist(await upstream.text()))
  }
  for (const name of PASS_HEADERS) {
    const value = upstream.headers.get(name)
    if (value) res.set(name, value)
  }
  if (!upstream.body || req.method === 'HEAD') return res.end()
  // A viewer who seeks or leaves drops the connection; that's not an error.
  await pipeline(Readable.fromWeb(upstream.body), res).catch(() => res.destroy())
}

// Video players can't send an auth header, so the signed URL is the permission; these stay above requireAuth.
router.get('/stream/:token/file', handle(async (req, res) => {
  const claims = await readToken(req, 'file')
  if (!claims) return res.status(401).json({ error: 'Link expired' })
  await forward(req, res, `/Videos/${claims.id}/stream`, new URLSearchParams({ static: 'true', mediaSourceId: claims.source }))
}))

router.get('/stream/:token/hls/*file', handle(async (req, res) => {
  const claims = await readToken(req, 'hls')
  if (!claims) return res.status(401).json({ error: 'Link expired' })
  const file = req.params.file.join('/')
  if (!HLS_FILE.test(file)) return res.status(404).json({ error: 'Not found' })
  const query = new URLSearchParams(claims.query)
  for (const [key, value] of segmentParams(req.query)) query.set(key, value)
  await forward(req, res, `/Videos/${claims.id}/${file}`, query)
}))

// Reading subtitles out of a big file can take minutes, and proxies give up on a silent connection long before that.
const SUBTITLE_PING_MS = 15_000

router.get('/stream/:token/subtitles/:index', handle(async (req, res) => {
  const claims = await readToken(req)
  if (!claims) return res.status(401).json({ error: 'Link expired' })
  if (!/^\d{1,4}$/.test(req.params.index)) return res.status(404).json({ error: 'Not found' })
  const abort = new AbortController()
  res.on('close', () => abort.abort())
  res.type('text/vtt').set('X-Accel-Buffering', 'no').set('Cache-Control', 'private, no-store')
  const ping = setInterval(() => res.write(res.headersSent ? 'NOTE\n\n' : 'WEBVTT\n\n'), SUBTITLE_PING_MS)
  try {
    const upstream = await openStream(`/Videos/${claims.id}/${claims.source}/Subtitles/${req.params.index}/0/Stream.vtt`, '', { signal: abort.signal })
    if (!upstream.ok) throw new JellyfinError(upstream.status === 404 ? 'not_found' : 'refused', upstream.status === 404 ? 404 : 502)
    const text = (await upstream.text()).replace(/^\uFEFF/, '')
    res.end(res.headersSent ? text.replace(/^WEBVTT[^\n]*\n/, '') : text)
  } catch (err) {
    if (!abort.signal.aborted) throw err instanceof JellyfinError ? err : new JellyfinError('unreachable')
  } finally {
    clearInterval(ping)
  }
}))

router.use(requireAuth)

function requireAdmin(req, res, next) {
  if (req.profile?.role !== 'admin') return res.status(403).json({ error: 'Admin required' })
  next()
}

const publicTitle = ({ path, ...title }) => title
const publicEpisode = ({ id, ...episode }) => episode

router.get('/titles', handle(async (_req, res) => res.json((await listTitles()).map(publicTitle))))

// Is this title on the server? Asked with what the client knows about it.
router.get('/match', handle(async (req, res) => {
  const { type, title, tmdbId, year } = req.query
  if (!TYPES.includes(type)) return res.status(400).json({ error: 'type is required' })
  const local = await findLocal({ type, title: String(title ?? ''), tmdbId: Number(tmdbId) || null, year: Number(year) || null })
  if (!local) return res.json({ available: false })
  res.json({ available: true, id: local.id, episodes: local.episodes?.map(publicEpisode) ?? null })
}))

router.get('/titles/:id', handle(async (req, res) => {
  const { config, title } = await getTitle(req.params.id)
  const [episodes, overview] = await Promise.all([episodesOf(config, title), overviewOf(config, title.id)])
  res.json({ ...publicTitle(title), overview, episodes: episodes?.map(publicEpisode) ?? null })
}))

router.get('/titles/:id/poster', handle(async (req, res) => {
  const { title } = await getTitle(req.params.id)
  if (!title.poster) return res.status(404).json({ error: 'Not found' })
  // The client puts the image tag in the URL, so a new poster gets a new address.
  await forward(req, res, `/Items/${title.id}/Images/Primary`, new URLSearchParams({ fillWidth: '360', quality: '85', tag: title.poster }), 'private, max-age=604800')
}))

// { source, audio, subtitle } for exact tracks (subtitle null = off), { languages: { audio, subtitles } } for whatever fits.
function wantedTracks(value) {
  const { source, audio, subtitle, languages } = value && typeof value === 'object' ? value : {}
  return {
    source, audio, subtitle: subtitle === null || Number.isInteger(subtitle) ? subtitle : undefined,
    languages: { audio: languageOf(languages?.audio), subtitles: languageOf(languages?.subtitles) },
  }
}

router.post('/titles/:id/play', handle(async (req, res) => {
  const { config, title } = await getTitle(req.params.id)
  const episodes = await episodesOf(config, title)
  const { season, episode, player, tracks: wanted } = req.body ?? {}
  const file = episodes ? episodes.find((e) => e.season === season && e.episode === episode) : title
  if (!file) return res.status(404).json({ error: 'Not found' })
  const { duration, tracks, ...claims } = await preparePlayback(config, file.id, req.profile.profileId, { apple: player === 'apple', wanted: wantedTracks(wanted) })
  const token = jwt.sign(claims, await streamSecret(), { audience: AUDIENCE, expiresIn: STREAM_TTL, algorithm: 'HS256' })
  const stream = `${BASE}/stream/${token}`
  res.json({ url: `${stream}/${claims.kind === 'file' ? 'file' : 'hls/master.m3u8'}`, kind: claims.kind, duration, tracks, subtitlesUrl: `${stream}/subtitles/` })
}))

router.use(requireAdmin)

function folderFrom(source) {
  const path = typeof source?.path === 'string' ? source.path.trim() : ''
  return TYPES.includes(source?.type) && path ? { type: source.type, path } : null
}

router.get('/admin', handle(async (_req, res) => res.json(await status())))

router.put('/admin', handle(async (req, res) => {
  const url = normalizeUrl(req.body?.url)
  if (!url) throw new JellyfinError('bad_url', 400)
  let apiKey = typeof req.body?.apiKey === 'string' ? req.body.apiKey.trim() : ''
  if (!apiKey) {
    // A saved key is only ever sent to the server it was saved for.
    const saved = await loadConfig()
    if (saved?.url !== url) throw new JellyfinError('key_required', 400)
    apiKey = saved.apiKey
  }
  if (!/^[\w-]{1,256}$/.test(apiKey)) throw new JellyfinError('bad_key', 400)
  await connect(url, apiKey)
  res.json(await status())
}))

router.delete('/admin', handle(async (_req, res) => {
  await disconnect()
  res.json({ configured: false })
}))

router.get('/browse', handle(async (req, res) => {
  res.json(await browse(typeof req.query.path === 'string' ? req.query.path : ''))
}))

router.post('/folders', handle(async (req, res) => {
  const folder = folderFrom(req.body)
  if (!folder) return res.status(400).json({ error: 'type and path are required' })
  await addFolder(folder.type, folder.path)
  res.status(201).json(await status())
}))

router.delete('/folders', handle(async (req, res) => {
  const folder = folderFrom(req.query)
  if (!folder) return res.status(400).json({ error: 'type and path are required' })
  await removeFolder(folder.type, folder.path)
  res.json(await status())
}))

router.post('/scan', handle(async (_req, res) => {
  await scan()
  res.json(await status())
}))

export default router
