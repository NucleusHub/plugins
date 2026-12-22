<script setup>
// "On your server": play or resume, and the episode list for a show.
import { ref, computed, watch } from 'vue'
import { useI18n } from '@core/useI18n.js'
import { clock, episodeToPlay, resumeAt } from './playback.js'

const props = defineProps({
  episodes: { type: Array, default: null },
  // The watchlist title that keeps the progress, or null.
  item: { type: Object, default: null },
})
const emit = defineEmits(['play'])

const { t } = useI18n()
const open = ref(false)
const season = ref(null)

const nextUp = computed(() => episodeToPlay(props.item, props.episodes))
const resumeFrom = computed(() => resumeAt(props.item, nextUp.value))
const seasons = computed(() => [...new Set((props.episodes ?? []).map((e) => e.season))])
const seasonName = (n) => (n ? t('watchlist.progress.season', { number: n }) : t('watchlist.local.specials'))
const shown = computed(() => (props.episodes ?? []).filter((e) => e.season === season.value))
const label = (e) => [t('watchlist.local.episode', e), e.title].filter(Boolean).join(' · ')
watch(() => props.episodes, () => { season.value = nextUp.value?.season ?? null }, { immediate: true })
</script>

<template>
  <section class="flex flex-col mb-7">
    <h2 class="wl-heading">{{ t('watchlist.local.onServer') }}</h2>
    <div v-glass class="wl-group">
      <button type="button" class="wl-row" @click="emit('play', nextUp)">
        <span class="shrink-0 w-9 h-9 rounded-full bg-gradient-to-br from-indigo-500 to-violet-500 text-white grid place-items-center">
          <svg class="w-3.5 h-3.5" viewBox="0 0 24 24" fill="currentColor"><path d="M8 5v14l11-7z" /></svg>
        </span>
        <span class="min-w-0 flex-1 flex flex-col gap-0.5">
          <span class="truncate">{{ resumeFrom ? t('watchlist.local.resume', { time: clock(resumeFrom) }) : t('watchlist.local.play') }}</span>
          <span v-if="nextUp" class="wl-sub">{{ label(nextUp) }}</span>
        </span>
      </button>
      <template v-if="episodes">
        <button type="button" class="wl-row" :aria-expanded="open" @click="open = !open">
          <span class="flex-1">{{ t('watchlist.local.episodes', { count: episodes.length }) }}</span>
          <svg :class="['w-3.5 h-3.5 text-slate-400 transition-transform', open ? 'rotate-90' : '']" fill="none" stroke="currentColor" stroke-width="2.5" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" d="m8.25 4.5 7.5 7.5-7.5 7.5" /></svg>
        </button>
        <template v-if="open">
          <div v-if="seasons.length > 1" class="p-3 overflow-x-auto no-scrollbar">
            <div class="wl-seg wl-seg-static" role="tablist">
              <button v-for="n in seasons" :key="n" type="button" role="tab" :aria-selected="season === n ? 'true' : 'false'" class="wl-seg-item" @click="season = n">{{ seasonName(n) }}</button>
            </div>
          </div>
          <button v-for="e in shown" :key="e.episode" type="button" class="wl-row" @click="emit('play', e)">
            <span class="min-w-0 flex-1 truncate">{{ label(e) }}</span>
            <span class="text-sm tabular-nums text-[var(--wl-text-2)]">{{ clock(e.duration) }}</span>
          </button>
        </template>
      </template>
    </div>
    <p v-if="!item" class="wl-foot">{{ t('watchlist.local.keepPlace') }}</p>
  </section>
</template>
