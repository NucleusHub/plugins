import { shallowRef } from 'vue'
import { getTitle } from './api.js'
import { episodeToPlay } from './playback.js'

// What's playing: { host, id, title, item, episodes, episode }; watchlistOverlay.vue shows it.
// `item` is the watchlist title that keeps the progress, or null when it isn't in the watchlist.
export const session = shallowRef(null)

export async function play({ host, id, type, title, item = null, episodes, episode }) {
  if (type === 'show') episodes ??= (await getTitle(id)).episodes
  if (type === 'show' && !episodes.length) throw new Error('No episodes')
  session.value = { host, id, title, item, episodes: episodes ?? null, episode: episode ?? episodeToPlay(item, episodes) }
}
