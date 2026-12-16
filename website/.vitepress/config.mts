import { defineConfig, type DefaultTheme } from 'vitepress'

const repo = 'https://github.com/hunghg255/napi-zig-system-ocr'

function sidebar(prefix: '' | '/vi', t: (en: string, vi: string) => string): DefaultTheme.SidebarItem[] {
  return [
    {
      text: t('Introduction', 'Giới thiệu'),
      items: [
        { text: t('What is system-ocr?', 'system-ocr là gì?'), link: `${prefix}/guide/introduction` },
        { text: t('Getting started', 'Bắt đầu'), link: `${prefix}/guide/getting-started` },
      ],
    },
    {
      text: t('Guide', 'Hướng dẫn'),
      items: [
        { text: t('API reference', 'Tham chiếu API'), link: `${prefix}/guide/api` },
        { text: t('Browser & WebAssembly', 'Trình duyệt & WebAssembly'), link: `${prefix}/guide/browser` },
        { text: t('Tesseract engine', 'Engine Tesseract'), link: `${prefix}/guide/tesseract` },
        { text: t('Searchable PDF (EmbedPDF)', 'PDF scan có lớp chữ (EmbedPDF)'), link: `${prefix}/guide/searchable-pdf` },
        { text: t('How it works', 'Cách hoạt động'), link: `${prefix}/guide/how-it-works` },
      ],
    },
    {
      text: 'Playground',
      items: [{ text: t('Try it in the browser', 'Chạy thử trên trình duyệt'), link: `${prefix}/playground` }],
    },
  ]
}

const en = (s: string) => s
const vi = (_: string, s: string) => s

export default defineConfig({
  title: 'system-ocr',
  description: 'OCR through the operating system (Vision, Windows.Media.Ocr) for Node.js, written in Zig with napi-zig, with a WebAssembly build for browsers.',
  base: '/napi-zig-system-ocr/',
  cleanUrls: true,
  lastUpdated: false,
  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: '/napi-zig-system-ocr/logo.svg' }],
    ['meta', { name: 'theme-color', content: '#f7a41d' }],
  ],
  markdown: { theme: { light: 'github-light', dark: 'github-dark' } },
  vite: {
    // The playground's module: keep its top-level await and the .wasm
    // asset as they are.
    build: { target: 'es2022' },
    // The Tesseract worker (tesseract-worker.mjs) as an ES module worker.
    worker: { format: 'es' },
    optimizeDeps: { exclude: ['@emnapi/core', '@emnapi/runtime'] },
  },
  themeConfig: {
    logo: '/logo.svg',
    socialLinks: [{ icon: 'github', link: repo }],
    search: { provider: 'local' },
    footer: {
      message: 'Released under the MIT License. A port of @napi-rs/system-ocr.',
      copyright: 'Copyright © napi-zig-system-ocr contributors',
    },
  },
  locales: {
    root: {
      label: 'English',
      lang: 'en-US',
      themeConfig: {
        nav: [
          { text: 'Guide', link: '/guide/getting-started', activeMatch: '/guide/' },
          { text: 'API', link: '/guide/api' },
          { text: 'Playground', link: '/playground' },
        ],
        sidebar: { '/': sidebar('', en) },
        editLink: { pattern: `${repo}/edit/main/website/:path`, text: 'Edit this page on GitHub' },
      },
    },
    vi: {
      label: 'Tiếng Việt',
      lang: 'vi-VN',
      description: 'OCR bằng engine của hệ điều hành (Vision, Windows.Media.Ocr) cho Node.js, viết bằng Zig với napi-zig, có bản WebAssembly cho trình duyệt.',
      themeConfig: {
        nav: [
          { text: 'Hướng dẫn', link: '/vi/guide/getting-started', activeMatch: '/vi/guide/' },
          { text: 'API', link: '/vi/guide/api' },
          { text: 'Playground', link: '/vi/playground' },
        ],
        sidebar: { '/vi/': sidebar('/vi', vi) },
        editLink: { pattern: `${repo}/edit/main/website/:path`, text: 'Sửa trang này trên GitHub' },
        outline: { label: 'Trên trang này' },
        docFooter: { prev: 'Trang trước', next: 'Trang sau' },
        darkModeSwitchLabel: 'Giao diện',
        sidebarMenuLabel: 'Menu',
        returnToTopLabel: 'Lên đầu trang',
        langMenuLabel: 'Đổi ngôn ngữ',
      },
    },
  },
})
