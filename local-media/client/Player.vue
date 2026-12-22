<script setup>
// Plays one file from the server and keeps the title's progress. One mount per file.
import { ref, computed, watch, onMounted, onBeforeUnmount } from 'vue'
import { useRoute } from 'vue-router'
import { Spinner } from '@core/icons'
import { useI18n } from '@core/useI18n.js'
import { startPlayback } from './api.js'
import { session } from './player.js'
import { localPlayUrl, episodeAfter, resumeAt } from './playback.js'

const props = defineProps({ playing: { type: Object, required: true } })

const SAVE_EVERY_MS = 15_000
const FINISHED = 0.95

const { t } = useI18n()
const route = useRoute()
const { host, id, title, episodes, episode } = props.playing

const video = ref(null)
const loading = ref(true)
const failed = ref(false)
const next = episodeAfter(episode, episodes)
const subtitle = computed(() => (episode ? [t('watchlist.local.episode', episode), episode.title].filter(Boolean).join(' · ') : ''))

let item = props.playing.item
let hls = null
let gone = false
let finished = false
let queue = Promise.resolve()

// One save at a time, so an older position can't land after a newer one.
function save(action) {
  if (item) queue = queue.then(async () => { item = await action() }).catch(() => {})
  return queue
}

function savePosition() {
  const el = video.value
  if (finished || !el || !(el.duration > 0) || el.currentTime < 5) return
  const { currentTime: position, duration } = el
  save(() => host.savePlayback(item, { url: localPlayUrl(location.origin, item._id, episode), position, duration }))
}

function finish() {
  if (finished) return queue
  finished = true
  return save(() => host.markWatched(item, episode))
}

const close = () => { session.value = null }

async function playNext() {
  await finish()
  if (!gone) session.value = next ? { ...props.playing, item, episode: next } : null
}

const fail = () => { failed.value = true; loading.value = false }

async function load() {
  const start = resumeAt(item, episode)
  try {
    const { url, kind } = await startPlayback(id, episode)
    const Hls = kind === 'hls' ? (await import('hls.js')).default : null
    if (gone) return
    const el = video.value
    if (Hls?.isSupported()) {
      hls = new Hls({ startPosition: start || -1 })
      hls.on(Hls.Events.ERROR, (_, e) => { if (e.fatal) fail() })
      hls.loadSource(url)
      hls.attachMedia(el)
    } else {
      el.addEventListener('loadedmetadata', () => { if (start) el.currentTime = start }, { once: true })
      el.src = url
    }
    // Refused without a click, e.g. from a direct link; the controls are there.
    el.play().catch(() => {})
  } catch {
    if (!gone) fail()
  }
}

const timer = setInterval(() => { if (video.value && !video.value.paused) savePosition() }, SAVE_EVERY_MS)
const onKey = (e) => { if (e.key === 'Escape') close() }

onMounted(() => {
  window.addEventListener('keydown', onKey)
  load()
})
watch(() => route.fullPath, close)

onBeforeUnmount(() => {
  gone = true
  clearInterval(timer)
  window.removeEventListener('keydown', onKey)
  const el = video.value
  if (el?.duration > 0 && el.currentTime / el.duration >= FINISHED) finish()
  else savePosition()
  if (item) queue.then(() => host.reload())
  hls?.destroy()
  // Drops the connection to the server.
  el?.removeAttribute('src')
  el?.load()
})
</script>

<template>
  <div role="dialog" aria-modal="true" :aria-label="title" class="wl-player fixed inset-0 z-[250] bg-black text-white flex flex-col">
    <div class="flex items-center gap-3 px-4 py-3">
      <button type="button" :title="t('watchlist.detail.close')" :aria-label="t('watchlist.detail.close')" class="nuc-press cursor-pointer w-10 h-10 shrink-0 grid place-items-center rounded-full bg-white/15 hover:bg-white/25 transition-colors" @click="close">
        <svg class="w-4 h-4" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24"><path stroke-linecap="round" d="M6 6l12 12M18 6 6 18" /></svg>
      </button>
      <div class="min-w-0 flex-1">
        <p class="font-semibold truncate">{{ title }}</p>
        <p v-if="subtitle" class="text-sm text-white/60 truncate">{{ subtitle }}</p>
      </div>
      <button v-if="next" type="button" class="wl-btn !text-white !bg-white/15 hover:!bg-white/25" @click="playNext">{{ t('watchlist.local.next') }}</button>
    </div>
    <div class="relative flex-1 min-h-0">
      <video
        ref="video"
        controls
        playsinline
        class="absolute inset-0 w-full h-full"
        @loadeddata="loading = false"
        @pause="savePosition"
        @ended="playNext"
        @error="fail"
      />
      <div v-if="loading || failed" class="absolute inset-0 grid place-items-center pointer-events-none">
        <p v-if="failed" class="px-6 text-center text-white/80">{{ t('watchlist.local.failed') }}</p>
        <Spinner v-else class="w-8 h-8 animate-spin text-white/70" />
      </div>
    </div>
  </div>
</template>
