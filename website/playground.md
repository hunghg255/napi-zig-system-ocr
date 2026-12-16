---
layout: page
title: Playground
---

<div class="playground-page">

# Playground

The real `wasm32-wasi` build of the addon, loaded through emnapi:
[Tesseract](/guide/tesseract#in-the-browser-webassembly) in a Web Worker, or
the browser's `TextDetector` through [`browser-ocr.mjs`](/guide/browser).
Your images never leave your browser.

<Playground lang="en" />

</div>

<style>
.playground-page { max-width: 1200px; margin: 0 auto; padding: 32px 24px 64px; }
.playground-page h1 { font-size: 32px; font-weight: 700; margin-bottom: 8px; }
.playground-page > p { color: var(--vp-c-text-2); }
.playground-page a { color: var(--vp-c-brand-1); text-decoration: underline; }
</style>
