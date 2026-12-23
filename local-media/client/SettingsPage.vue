<script setup>
// Admin only: the Jellyfin server and the folders it reads movies and shows from.
import { ref, computed, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from '@core/useI18n.js'
import { useAuth } from '@core/auth/useAuth.js'
import { getStatus, saveServer, removeServer, browseFolders, addFolder, removeFolder, scanLibrary } from './api.js'

const KNOWN = ['bad_url', 'key_required', 'bad_key', 'unreachable', 'not_jellyfin', 'no_user', 'overlap', 'bad_path']
const SCAN_POLL_MS = 3_000

const { t } = useI18n()
const { profile } = useAuth()
const isAdmin = computed(() => profile.value?.role === 'admin')
const status = ref(null)
const url = ref('')
const apiKey = ref('')
const problem = ref('')
const busy = ref(false)
const path = ref('')
const listing = ref([])

const online = computed(() => status.value?.configured && !status.value.error)
const reason = (code) => t(`watchlist.local.error.${KNOWN.includes(code) ? code : 'other'}`)
const serverLine = computed(() => {
  const s = status.value
  return s.error ? reason(s.error) : `${s.server.name} · Jellyfin ${s.server.version}`
})

let timer = null
let gone = false
function show(next) {
  status.value = next
  clearTimeout(timer)
  if (gone) return
  if (next.scanning) timer = setTimeout(() => getStatus().then(show).catch(() => {}), SCAN_POLL_MS)
}

async function run(action) {
  if (busy.value) return false
  busy.value = true
  problem.value = ''
  try {
    show(await action())
    return true
  } catch (err) {
    problem.value = reason(err.code)
    return false
  } finally {
    busy.value = false
  }
}

async function browse(to) {
  path.value = to
  listing.value = await browseFolders(to).catch(() => [])
}

async function connect() {
  if (!(await run(() => saveServer({ url: url.value, apiKey: apiKey.value })))) return
  apiKey.value = ''
  browse('')
}

async function add(type) {
  if (await run(() => addFolder({ type, path: path.value.trim() }))) browse('')
}

onMounted(async () => {
  if (!isAdmin.value || !(await run(getStatus))) return
  url.value = status.value.url ?? ''
  if (online.value) browse('')
})
onBeforeUnmount(() => {
  gone = true
  clearTimeout(timer)
})
</script>

<template>
  <h1 class="px-1 pb-6 text-[34px] leading-tight font-bold tracking-[-0.02em]">{{ t('watchlist.local.title') }}</h1>
  <p v-if="!isAdmin" class="px-1 text-[var(--wl-text-2)]">{{ t('watchlist.local.askAdmin') }}</p>
  <template v-else>
    <p v-if="problem" role="alert" class="mb-5 px-1 text-sm text-[var(--wl-danger)]">{{ problem }}</p>

    <section class="flex flex-col mb-7">
      <h2 class="wl-heading">{{ t('watchlist.local.server') }}</h2>
      <div v-glass class="wl-group">
        <div v-if="status?.configured" class="wl-row">
          <span class="min-w-0 flex-1 flex flex-col gap-0.5">
            <span class="truncate">{{ status.url }}</span>
            <span :class="['wl-sub', status.error ? '!text-[var(--wl-danger)]' : '']">{{ serverLine }}</span>
          </span>
        </div>
        <form class="flex flex-col gap-3 p-4" @submit.prevent="connect">
          <input v-model="url" type="url" autocomplete="off" spellcheck="false" :aria-label="t('watchlist.local.url')" placeholder="http://192.168.1.10:8096" class="wl-field font-mono" />
          <input v-model="apiKey" type="password" autocomplete="off" :placeholder="t(status?.configured ? 'watchlist.local.keyKeep' : 'watchlist.local.key')" class="wl-field font-mono" />
          <button type="submit" class="wl-btn wl-btn-primary" :disabled="busy || !url.trim() || (!apiKey.trim() && !status?.configured)">{{ t('watchlist.local.connect') }}</button>
        </form>
        <button v-if="status?.configured" type="button" class="wl-row" :disabled="busy" @click="run(removeServer)"><span class="text-[var(--wl-danger)]">{{ t('watchlist.local.disconnect') }}</span></button>
      </div>
      <p class="wl-foot">{{ t('watchlist.local.serverFoot') }}</p>
    </section>

    <template v-if="online">
      <section class="flex flex-col mb-7">
        <h2 class="wl-heading">{{ t('watchlist.local.folders') }}</h2>
        <div v-glass class="wl-group">
          <div v-for="f in status.folders" :key="f.type + f.path" class="wl-row">
            <span class="min-w-0 flex-1 flex flex-col gap-0.5">
              <span class="truncate">{{ f.path }}</span>
              <span class="wl-sub">{{ t(f.type === 'movie' ? 'watchlist.type.movies' : 'watchlist.type.shows') }} · {{ f.library }}</span>
            </span>
            <button v-if="f.managed" type="button" :disabled="busy" class="cursor-pointer text-sm text-[var(--wl-danger)]" @click="run(() => removeFolder(f))">{{ t('watchlist.form.remove') }}</button>
          </div>
          <button type="button" class="wl-row" :disabled="busy || status.scanning" @click="run(scanLibrary)"><span class="text-[var(--wl-accent)]">{{ t('watchlist.local.scan') }}</span></button>
        </div>
        <p class="wl-foot">{{ status.scanning ? t('watchlist.local.scanning') : t('watchlist.local.found', status.counts) }}</p>
      </section>

      <section class="flex flex-col mb-7">
        <h2 class="wl-heading">{{ t('watchlist.local.addFolder') }}</h2>
        <div v-glass class="wl-group">
          <form class="flex flex-col gap-3 p-4" @submit.prevent="browse(path.trim())">
            <input v-model="path" type="text" spellcheck="false" :aria-label="t('watchlist.local.addFolder')" placeholder="/media/MCU Shows" class="wl-field font-mono" />
            <div class="flex gap-2">
              <button type="button" class="wl-btn wl-btn-secondary flex-1" :disabled="busy || !path.trim()" @click="add('show')">{{ t('watchlist.local.addShows') }}</button>
              <button type="button" class="wl-btn wl-btn-secondary flex-1" :disabled="busy || !path.trim()" @click="add('movie')">{{ t('watchlist.local.addMovies') }}</button>
            </div>
          </form>
          <div class="max-h-72 overflow-y-auto">
            <button v-for="d in listing" :key="d.path" type="button" class="wl-row" @click="browse(d.path)">
              <span class="min-w-0 flex-1 truncate">{{ d.name }}</span>
              <svg class="w-3.5 h-3.5 text-slate-400" fill="none" stroke="currentColor" stroke-width="2.5" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" d="m8.25 4.5 7.5 7.5-7.5 7.5" /></svg>
            </button>
          </div>
        </div>
        <p class="wl-foot">{{ t('watchlist.local.addFolderFoot') }}</p>
      </section>

      <section v-if="!status.scanning && status.unmatched.length" class="flex flex-col mb-7">
        <h2 class="wl-heading">{{ t('watchlist.local.unmatched') }}</h2>
        <div v-glass class="wl-group">
          <div v-for="u in status.unmatched" :key="u.path" class="wl-row">
            <span class="min-w-0 flex-1 flex flex-col gap-0.5">
              <span class="truncate">{{ u.title }}</span>
              <span class="wl-sub">{{ u.path }}</span>
            </span>
          </div>
        </div>
        <p class="wl-foot">{{ t('watchlist.local.unmatchedFoot') }}</p>
      </section>
    </template>
  </template>
</template>
