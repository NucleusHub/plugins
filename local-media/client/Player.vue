<script setup>
// Plays one file from the server and keeps the title's progress. One mount per file.
import { ref, shallowRef, computed, watch, onMounted, onBeforeUnmount } from 'vue'
import { useRoute } from 'vue-router'
import { Spinner } from '@core/icons'
import { useI18n } from '@core/useI18n.js'
import { startPlayback } from './api.js'
import { session } from './player.js'
import { localPlayUrl, episodeAfter, resumeAt, samePlace } from './playback.js'
import TrackMenu from './TrackMenu.vue'

const props = defineProps({ playing: { type: Object, required: true } })

const SAVE_EVERY_MS = 15_000
const FINISHED = 0.95
// The languages picked last time, used for whatever plays next.
const LANGUAGES = 'local-media:languages'

const { t } = useI18n()
const route = useRoute()
const { host, id, title, episodes, episode } = props.playing

const video = ref(null)
const loading = ref(true)
const failed = ref(false)
// The file's tracks with the ones in use, and the text subtitles on screen.
const tracks = shallowRef(null)
const menuOpen = ref(false)
const subtitles = ref({ url: '', state: '' })
const next = episodeAfter(episode, episodes)
const subtitle = computed(() => (episode ? [t('watchlist.local.episode', episode), episode.title].filter(Boolean).join(' · ') : ''))

let item = props.playing.item
let hls = null
let subtitlesUrl = ''
let attempt = 0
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
// Emptying the player between two streams also reports an error.
const onError = () => { if (video.value?.getAttribute('src')) fail() }

// Drops the connection to the server.
function unload() {
  hls?.destroy()
  hls = null
  video.value?.removeAttribute('src')
  video.value?.load()
}

function showSubtitles(index) {
  const track = tracks.value.subtitles.find((s) => s.index === index)
  subtitles.value = track && !track.burn ? { url: subtitlesUrl + index, state: 'loading' } : { url: '', state: '' }
}

// `wanted` names exact tracks; without it the languages picked last time apply.
async function load(wanted, from) {
  const mine = ++attempt
  loading.value = true
  failed.value = false
  try {
    const answer = await startPlayback(id, episode, wanted ?? { languages: host.saved?.(LANGUAGES) ?? {} })
    const { url, kind, duration } = answer
    const Hls = kind === 'hls' ? (await import('hls.js')).default : null
    if (gone || mine !== attempt) return
    const start = from ? samePlace(from.position, from.duration, duration) : resumeAt(item, episode, duration)
    tracks.value = answer.tracks
    subtitlesUrl = answer.subtitlesUrl
    showSubtitles(answer.tracks.selected.subtitle)
    const el = video.value
    if (Hls?.isSupported()) {
      hls = new Hls({ startPosition: start || -1, renderTextTracksNatively: false })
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
    if (!gone && mine === attempt) fail()
  }
}

// Text subtitles switch on the spot; another audio track or drawn-in subtitles need a new stream from the same moment.
function choose({ audio, subtitle }) {
  const { selected, audio: audios, subtitles: texts } = tracks.value
  const now = { source: selected.source, audio: selected.audio, subtitle: selected.subtitle, ...audio, ...(subtitle === undefined ? {} : { subtitle }) }
  const languages = { ...host.saved?.(LANGUAGES) }
  if (audio) languages.audio = audios.find((a) => a.source === audio.source && a.index === audio.audio)?.language ?? null
  if (subtitle !== undefined) languages.subtitles = texts.find((s) => s.index === subtitle)?.language ?? null
  host.save?.(LANGUAGES, languages)

  const drawn = (index) => !!texts.find((s) => s.index === index)?.burn
  if (!audio && !drawn(selected.subtitle) && !drawn(subtitle)) {
    tracks.value = { ...tracks.value, selected: now }
    return showSubtitles(subtitle)
  }
  const el = video.value
  const from = el.duration > 0 ? { position: el.currentTime, duration: el.duration } : undefined
  savePosition()
  unload()
  subtitles.value = { url: '', state: '' }
  // A version has its own subtitles, so there the language decides.
  load(now.source === selected.source ? now : { source: now.source, audio: now.audio, languages }, from)
}

function onSubtitles(e) {
  e.target.track.mode = 'showing'
  subtitles.value = { ...subtitles.value, state: '' }
}

const timer = setInterval(() => { if (video.value && !video.value.paused) savePosition() }, SAVE_EVERY_MS)
const onKey = (e) => {
  if (e.key !== 'Escape') return
  if (menuOpen.value) menuOpen.value = false
  else close()
}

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
  unload()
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
      <TrackMenu v-if="tracks" v-model:open="menuOpen" :tracks="tracks" :state="subtitles.state" @choose="choose" />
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
        @error="onError"
      >
        <track v-if="subtitles.url" :key="subtitles.url" kind="subtitles" :src="subtitles.url" :label="t('watchlist.local.subtitles')" default @load="onSubtitles" @error="subtitles.state = 'failed'" />
      </video>
      <div v-if="loading || failed" class="absolute inset-0 grid place-items-center pointer-events-none">
        <p v-if="failed" class="px-6 text-center text-white/80">{{ t('watchlist.local.failed') }}</p>
        <Spinner v-else class="w-8 h-8 animate-spin text-white/70" />
      </div>
    </div>
  </div>
</template>
