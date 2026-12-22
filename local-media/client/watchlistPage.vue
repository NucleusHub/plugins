<script setup>
import SettingsPage from './SettingsPage.vue'
import TitlePage from './TitlePage.vue'

defineProps({
  page: { type: String, required: true },
  arg: { type: String, default: '' },
  host: { type: Object, required: true },
  asTab: { type: Boolean, default: false },
})
</script>

<template>
  <SettingsPage v-if="page === 'settings'" />
  <TitlePage v-else :id="arg" :host="host" />
</template>
