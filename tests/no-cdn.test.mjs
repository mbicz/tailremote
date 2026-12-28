import { test, expect } from 'bun:test';

test('viewer never fetches translations from an outside host', async () => {
  const calls = [];
  globalThis.fetch = async (url) => { calls.push(String(url)); return { ok: false }; };
  Object.defineProperty(globalThis, 'navigator', { value: { languages: ['de-DE'], language: 'de-DE' }, configurable: true });
  const i18n = await import('../web/i18n.js');
  await i18n.initLanguage();
  await new Promise((r) => setTimeout(r, 50));
  expect(calls.filter((u) => /^https?:/.test(u))).toEqual([]);
});
