<script setup>
// The player's "Audio and subtitles" button with its menu; hidden when there's nothing to choose.
import { computed, ref, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from '@core/useI18n.js'
import { trackRows } from './playback.js'

const props = defineProps({
  tracks: { type: Object, required: true },
  // '', 'loading' or 'failed': how the text subtitles are doing.
  state: { type: String, default: '' },
})
const emit = defineEmits(['choose'])
const open = defineModel('open', { type: Boolean, default: false })

const { t, locale } = useI18n()
const root = ref(null)
const options = computed(() => ({ locale: locale.value, unknown: t('watchlist.local.unknownLanguage') }))
const selected = computed(() => props.tracks.selected)
const audio = computed(() => trackRows(props.tracks.audio, options.value))
const subtitles = computed(() => trackRows(props.tracks.subtitles, options.value).map((row) => ({
  ...row, detail: [row.detail, row.track.forced && t('watchlist.local.forced')].filter(Boolean).join(' · '),
})))
const isAudio = ({ source, index }) => source === selected.value.source && index === selected.value.audio

function pickAudio(track) {
  open.value = false
  if (!isAudio(track)) emit('choose', { audio: { source: track.source, audio: track.index } })
}

function pickSubtitles(index) {
  open.value = false
  if (index !== selected.value.subtitle || props.state === 'failed') emit('choose', { subtitle: index })
}

const onDown = (e) => { if (open.value && !root.value?.contains(e.target)) open.value = false }
onMounted(() => window.addEventListener('pointerdown', onDown))
onBeforeUnmount(() => window.removeEventListener('pointerdown', onDown))
</script>

<template>
  <div v-if="audio.length > 1 || subtitles.length" ref="root" class="relative">
    <button type="button" class="wl-btn !text-white !bg-white/15 hover:!bg-white/25" :aria-label="t('watchlist.local.tracks')" :title="t('watchlist.local.tracks')" aria-haspopup="menu" :aria-expanded="open" @click="open = !open">
      <svg class="w-5 h-5" fill="none" stroke="currentColor" stroke-width="1.8" viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="14" rx="3" /><path stroke-linecap="round" d="M7 11h4M14 11h3M7 15h2M12 15h5" /></svg>
      <span class="hidden sm:inline">{{ t('watchlist.local.tracks') }}</span>
    </button>
    <div v-if="open" role="menu" :aria-label="t('watchlist.local.tracks')" class="absolute right-0 top-full mt-2 z-10 w-72 max-w-[calc(100vw-2rem)] max-h-[70vh] overflow-y-auto rounded-2xl bg-neutral-900/95 ring-1 ring-white/15 p-2 text-[15px]">
      <template v-if="audio.length > 1">
        <p class="px-3 pt-2 pb-1 text-sm text-white/60">{{ t('watchlist.local.audio') }}</p>
        <button v-for="row in audio" :key="row.track.source + row.track.index" type="button" role="menuitemradio" :aria-checked="isAudio(row.track)" class="track-row" @click="pickAudio(row.track)">
          <span class="min-w-0 flex-1"><span class="block truncate">{{ row.label }}</span><span v-if="row.detail" class="block truncate text-sm text-white/60">{{ row.detail }}</span></span>
        </button>
      </template>
      <template v-if="subtitles.length">
        <p class="px-3 pt-2 pb-1 text-sm text-white/60">{{ t('watchlist.local.subtitles') }}</p>
        <button type="button" role="menuitemradio" :aria-checked="selected.subtitle === null" class="track-row" @click="pickSubtitles(null)">{{ t('watchlist.local.subtitlesOff') }}</button>
        <button v-for="row in subtitles" :key="row.track.index" type="button" role="menuitemradio" :aria-checked="row.track.index === selected.subtitle" class="track-row" @click="pickSubtitles(row.track.index)">
          <span class="min-w-0 flex-1"><span class="block truncate">{{ row.label }}</span><span v-if="row.detail" class="block truncate text-sm text-white/60">{{ row.detail }}</span></span>
        </button>
      </template>
    </div>
    <p v-if="state" role="status" class="absolute right-0 top-full mt-2 whitespace-nowrap rounded-full bg-black/70 px-3 py-1 text-sm">{{ t(state === 'failed' ? 'watchlist.local.subtitlesFailed' : 'watchlist.local.subtitlesLoading') }}</p>
  </div>
</template>

<style scoped>
.track-row { display: flex; align-items: center; gap: 0.75rem; width: 100%; min-height: 2.75rem; padding: 0.4rem 0.75rem; border-radius: 0.75rem; text-align: left; cursor: pointer; }
.track-row:hover, .track-row:focus-visible { background: rgb(255 255 255 / 0.12); }
.track-row[aria-checked='true']::after { content: '✓'; margin-left: auto; font-weight: 700; }
</style>
