<script setup>
// Every title on the server, in the watchlist or not.
import { ref, computed, onActivated, onMounted } from 'vue'
import { useI18n } from '@core/useI18n.js'
import { useAuth } from '@core/auth/useAuth.js'
import TitleCard from './TitleCard.vue'
import { getTitles } from './api.js'
import { browse, watchlistIndex } from './library.js'
import { play } from './player.js'

const props = defineProps({
  items: { type: Array, default: () => [] },
  host: { type: Object, required: true },
  placement: { type: String, default: 'tab' },
})

const { t } = useI18n()
const { profile } = useAuth()
const isAdmin = computed(() => profile.value?.role === 'admin')

// What was there last time shows at once; the server's answer replaces it.
const titles = ref(props.host.saved?.('local-media:titles') ?? null)
const problem = ref('')
async function load() {
  try {
    titles.value = await getTitles()
    props.host.save?.('local-media:titles', titles.value)
    problem.value = ''
  } catch (err) {
    problem.value = err.code === 'not_configured' ? 'setup' : 'failed'
  }
}
onMounted(load)
// Coming back to the tab refreshes it quietly.
onActivated(() => { if (titles.value || problem.value) load() })

// A failed refresh keeps the titles already on screen, with a note.
const blocked = computed(() => problem.value === 'setup' || (problem.value && !titles.value))

const type = ref('all')
const sort = ref('title')
const query = ref('')
const TYPES = [['all', 'watchlist.type.all'], ['movie', 'watchlist.type.movies'], ['show', 'watchlist.type.shows']]
const shown = computed(() => browse(titles.value ?? [], { type: type.value, query: query.value, sort: sort.value }))
const inWatchlist = computed(() => watchlistIndex(props.items))

const openPage = (page, arg, sheet = false) => props.host.open({ type: 'page', plugin: 'local-media', page, arg, sheet })
function open(title) {
  const item = inWatchlist.value(title)
  if (item) props.host.openItem(item._id)
  else if (title.tmdbId && props.host.hasTMDbKey) props.host.open({ type: 'title', kind: title.type, tmdbID: title.tmdbId })
  else openPage('title', title.id, true)
}
const start = (title) => play({ ...title, host: props.host, item: inWatchlist.value(title) }).catch(() => open(title))
</script>

<template>
  <section class="flex flex-col gap-5">
    <div v-if="blocked" class="flex flex-col items-center gap-3 py-16 text-center">
      <p class="text-lg font-semibold">{{ t(problem === 'setup' ? 'watchlist.local.notSetUp' : 'watchlist.local.offline') }}</p>
      <p class="max-w-[340px] text-sm text-[var(--wl-text-2)]">
        {{ t(problem === 'failed' ? 'watchlist.local.offlineHint' : isAdmin ? 'watchlist.local.setUpHint' : 'watchlist.local.askAdmin') }}
      </p>
      <button v-if="problem === 'failed'" type="button" class="wl-btn wl-btn-secondary" @click="load">{{ t('watchlist.state.retry') }}</button>
      <button v-if="isAdmin" type="button" class="wl-btn wl-btn-primary" @click="openPage('settings')">{{ t('watchlist.local.manage') }}</button>
    </div>
    <p v-else-if="!titles" class="text-center py-16 text-[var(--wl-text-2)]">{{ t('watchlist.state.loading') }}</p>

    <template v-else>
      <p v-if="problem" class="text-sm text-[var(--wl-text-2)]">{{ t('watchlist.local.offline') }}</p>
      <div class="flex flex-wrap items-center gap-2">
        <div class="wl-seg wl-seg-static" role="tablist">
          <button v-for="[key, label] in TYPES" :key="key" type="button" role="tab" :aria-selected="type === key ? 'true' : 'false'" class="wl-seg-item" @click="type = key">{{ t(label) }}</button>
        </div>
        <input v-model="query" type="search" :placeholder="t('watchlist.local.search')" :aria-label="t('watchlist.local.search')" class="wl-field flex-1 min-w-[160px]" />
        <select v-model="sort" :aria-label="t('watchlist.local.sort')" class="wl-field !w-auto cursor-pointer">
          <option value="title">{{ t('watchlist.local.sortTitle') }}</option>
          <option value="added">{{ t('watchlist.local.sortAdded') }}</option>
        </select>
        <button v-if="isAdmin" type="button" class="wl-btn wl-btn-secondary" @click="openPage('settings')">{{ t('watchlist.local.manage') }}</button>
      </div>

      <p v-if="!shown.length" class="text-center py-16 text-[var(--wl-text-2)]">{{ t(titles.length ? 'watchlist.local.noMatch' : 'watchlist.local.empty') }}</p>
      <div v-else class="grid gap-x-3 gap-y-5 grid-cols-3 sm:grid-cols-4 md:grid-cols-6">
        <TitleCard v-for="title in shown" :key="title.id" :title="title" :item="inWatchlist(title)" @open="open(title)" @play="start(title)" />
      </div>
    </template>
  </section>
</template>
