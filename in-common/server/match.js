export function norm(s) {
  return String(s ?? '')
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/^(the|a|an)\s+/, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
}

export function normIsbn(s) {
  const v = String(s ?? '').replace(/[^0-9xX]/g, '').toUpperCase()
  return v.length >= 10 ? v : ''
}

// Movie and show ids overlap at TMDb, and two different ids are two titles even with one name:
// the name only counts when one side has no id.
function watchlistParts(item) {
  const type = String(item?.type ?? '').toLowerCase()
  const id = item?.tmdbId
  const t = norm(item?.title)
  return { tmdb: id != null && id !== '' ? `tmdb:${type}:${id}` : null, name: t ? `${t}|${type}` : null }
}

export function watchlistRowKeys(row) {
  const { tmdb, name } = watchlistParts(row)
  return [tmdb, name && `ta:${name}`, name && !tmdb && `noid:${name}`].filter(Boolean)
}

export function watchlistQueryKeys(item) {
  const { tmdb, name } = watchlistParts(item)
  return [tmdb, name && `${tmdb ? 'noid' : 'ta'}:${name}`].filter(Boolean)
}

export function cardKeys(item) {
  const id = item?.cardId ?? item?.key
  return id ? [`card:${String(id)}`] : []
}

export function bookKeys(book) {
  const keys = []
  const isbn = normIsbn(book?.isbn)
  if (isbn) keys.push(`isbn:${isbn}`)
  const ident = book?.identifiers
  if (ident && typeof ident === 'object') {
    for (const [k, v] of Object.entries(ident)) {
      if (v == null) continue
      const val = String(v).trim().toLowerCase()
      if (val) keys.push(`id:${k}:${val}`)
    }
  }
  const title = norm(book?.title)
  const firstAuthor = norm(Array.isArray(book?.authors) ? book.authors[0] : book?.authors)
  if (title) keys.push(`ta:${title}|${firstAuthor}`)
  return keys
}
