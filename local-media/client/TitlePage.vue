<script setup>
// A title on the server that TMDb doesn't know (or can't be asked about), so it has no page of its own in Watchlist.
import { ref, onMounted } from 'vue'
import { useI18n } from '@core/useI18n.js'
import PlaySection from './PlaySection.vue'
import { getTitle, posterUrl } from './api.js'
import { play } from './player.js'

const props = defineProps({
  id: { type: String, required: true },
  host: { type: Object, required: true },
})

const { t } = useI18n()
const title = ref(null)
const failed = ref(false)
onMounted(async () => {
  try { title.value = await getTitle(props.id) } catch { failed.value = true }
})
const start = (episode) => play({ ...title.value, host: props.host, episode }).catch(() => {})
</script>

<template>
  <p v-if="!title" class="text-center py-16 text-[var(--wl-text-2)]">{{ t(failed ? 'watchlist.local.offline' : 'watchlist.state.loading') }}</p>
  <div v-else>
    <div class="flex flex-col items-center gap-3.5 pb-7 text-center">
      <div v-squircle class="w-[200px] aspect-[2/3] rounded-[22px] overflow-hidden bg-[var(--wl-well)]">
        <img v-if="title.poster" :src="posterUrl(title)" :alt="title.title" class="w-full h-full object-cover" />
      </div>
      <h1 class="text-[26px] leading-tight font-bold tracking-[-0.015em]">{{ title.title }}</h1>
      <p v-if="title.year" class="text-[15px] text-[var(--wl-text-2)]">{{ title.year }}</p>
    </div>
    <PlaySection v-if="!title.episodes || title.episodes.length" :episodes="title.episodes" @play="start" />
    <p v-if="title.overview" class="px-4 text-[15px] leading-relaxed whitespace-pre-line">{{ title.overview }}</p>
  </div>
</template>
