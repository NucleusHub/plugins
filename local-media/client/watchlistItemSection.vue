<script setup>
import { ref, computed, watch, onBeforeUnmount } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import PlaySection from './PlaySection.vue'
import { findTitle } from './api.js'
import { play } from './player.js'
import { parsePlay, sameEpisode } from './playback.js'

const props = defineProps({
  kind: { type: String, required: true },
  tmdbID: { type: Number, default: null },
  title: { type: String, default: '' },
  host: { type: Object, required: true },
  canNavigate: { type: Boolean, default: true },
  credits: { type: Object, default: null },
})

const route = useRoute()
const router = useRouter()
const local = ref(null)
const item = computed(() => props.host.item)

const start = (episode) => play({
  host: props.host, id: local.value.id, type: props.kind, title: props.title, item: item.value, episodes: local.value.episodes, episode,
}).catch(() => {})

let asked = 0
watch(() => [props.kind, props.tmdbID, props.title, item.value?._id].join('|'), async () => {
  const mine = ++asked
  local.value = null
  props.host.offerPlay(null)
  const found = await findTitle({ type: props.kind, tmdbId: props.tmdbID, title: props.title, year: item.value?.year }).catch(() => null)
  if (mine !== asked || !found?.available) return
  local.value = found
  props.host.offerPlay(() => start())
  // `?play=s1e2` (a saved local link) starts right away.
  const wanted = parsePlay(route.query.play)
  if (!wanted) return
  const { play: _, ...query } = route.query
  await router.replace({ path: route.path, query })
  start(found.episodes?.find((e) => sameEpisode(e, wanted)))
}, { immediate: true })

onBeforeUnmount(() => {
  asked++
  props.host.offerPlay(null)
})
</script>

<template>
  <PlaySection v-if="local" :episodes="local.episodes" :item="item" @play="start" />
</template>
