<script setup>
import { computed, defineAsyncComponent } from 'vue'
import { session } from './player.js'

const Player = defineAsyncComponent(() => import('./Player.vue'))
// A new file gets a new player.
const key = computed(() => `${session.value?.id}:${session.value?.episode?.season}:${session.value?.episode?.episode}`)
</script>

<template>
  <Player v-if="session" :key="key" :playing="session" />
</template>
