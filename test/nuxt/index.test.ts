import { mountSuspended } from '@nuxt/test-utils/runtime'
import { expect, it } from 'vitest'
import App from '~/app.vue'

it('トップページに、アプリの名前を見出しで表示する', async () => {
  const app = await mountSuspended(App, { route: '/' })

  expect(app.get('h1').text()).toBe('kakehashi')
})

it('トップページに、アプリの説明を表示する', async () => {
  const app = await mountSuspended(App, { route: '/' })

  expect(app.get('p').text()).toBe('AI が実装し、人間が確認しながら作っているアプリです。')
})
