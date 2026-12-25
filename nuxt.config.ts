// https://nuxt.com/docs/api/configuration/nuxt-config
export default defineNuxtConfig({
  modules: ['@nuxt/eslint', '@nuxt/test-utils/module'],
  devtools: { enabled: true },
  app: {
    head: {
      htmlAttrs: { lang: 'ja' },
      title: 'kakehashi',
    },
  },
  compatibilityDate: '2026-12-25',
  // 使い方の統計を、Nuxt の開発元に送らない
  telemetry: false,
  eslint: { config: { stylistic: true } },
})
