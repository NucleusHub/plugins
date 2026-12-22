<script setup>
import { useI18n } from '@core/useI18n.js'
import { posterUrl } from './api.js'

defineProps({
  title: { type: Object, required: true },
  // The same title in the watchlist, or null.
  item: { type: Object, default: null },
})
defineEmits(['open', 'play'])

const { t } = useI18n()
</script>

<template>
  <article class="flex flex-col gap-1.5 min-w-0">
    <div v-squircle class="relative aspect-[2/3] rounded-[14px] overflow-hidden bg-[var(--wl-well)] shadow-[0_8px_20px_-8px_rgb(0_0_0/0.45)]">
      <button type="button" class="cursor-pointer block w-full h-full" :title="title.title" @click="$emit('open')">
        <img v-if="title.poster" :src="posterUrl(title)" :alt="title.title" loading="lazy" class="w-full h-full object-cover" />
        <span v-else class="grid place-items-center w-full h-full p-2 text-sm font-semibold text-[var(--wl-text-2)] line-clamp-4">{{ title.title }}</span>
      </button>
      <span v-if="item" class="absolute top-1.5 left-1.5 grid place-items-center w-6 h-6 rounded-full bg-[#1BAF7A] text-white shadow pointer-events-none" :title="t('watchlist.local.inWatchlist')">
        <svg class="w-3.5 h-3.5" fill="none" stroke="currentColor" stroke-width="3" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" d="m5 13 4 4L19 7" /></svg>
      </span>
      <button
        type="button"
        :title="t('watchlist.local.play')"
        :aria-label="`${t('watchlist.local.play')}: ${title.title}`"
        class="nuc-press cursor-pointer absolute bottom-1.5 right-1.5 grid place-items-center w-9 h-9 rounded-full bg-black/55 backdrop-blur-md text-white hover:bg-black/75 transition-colors"
        @click="$emit('play')"
      >
        <svg class="w-3.5 h-3.5" viewBox="0 0 24 24" fill="currentColor"><path d="M8 5v14l11-7z" /></svg>
      </button>
    </div>
    <h3 class="text-[13px] font-semibold leading-tight text-[var(--wl-text)] line-clamp-2">{{ title.title }}</h3>
    <p v-if="title.year" class="text-xs text-[var(--wl-text-2)]">{{ title.year }}</p>
  </article>
</template>
