const fold = (s) => String(s ?? '').normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase()

// Pairs titles on the server with the watchlist: (title) => watchlist item or null.
export function watchlistIndex(items) {
  const byId = new Map(items.filter((i) => i.tmdbId).map((i) => [`${i.type}:${i.tmdbId}`, i]))
  const byName = new Map(items.map((i) => [`${i.type}:${fold(i.title)}`, i]))
  return (t) => {
    if (t.tmdbId && byId.has(`${t.type}:${t.tmdbId}`)) return byId.get(`${t.type}:${t.tmdbId}`)
    const named = byName.get(`${t.type}:${fold(t.title)}`) ?? byName.get(`${t.type}:${fold(t.originalTitle)}`)
    // Two different TMDb ids are two different titles, even with the same name.
    return named && !(t.tmdbId && named.tmdbId) ? named : null
  }
}

export function browse(titles, { type = 'all', query = '', sort = 'title' } = {}) {
  const q = fold(query.trim())
  const found = titles.filter((t) =>
    (type === 'all' || t.type === type) && (!q || fold(t.title).includes(q) || fold(t.originalTitle).includes(q)))
  const byTitle = (a, b) => a.title.localeCompare(b.title, undefined, { numeric: true })
  return found.sort(sort === 'added' ? (a, b) => (b.added ?? '').localeCompare(a.added ?? '') || byTitle(a, b) : byTitle)
}
