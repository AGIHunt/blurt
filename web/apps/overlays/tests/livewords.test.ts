import { createI18n } from '@blurt/i18n';
import { describe, expect, it } from 'vitest';
import EN from '../src/locales/en.json';
import ZH from '../src/locales/zh-Hans.json';
import { changeLine, nextWords, type LiveWords } from '../src/livewords';

const typed: LiveWords = { text: 'See you at three.', partial: '', typed: true };
const offered: LiveWords = { ...typed, offer: { key: 'Alt+Shift+E', ms: 4000 } };

describe('the words under the island', () => {
  it('listening, then what went in, then nothing', () => {
    expect(nextWords(null, { op: 'live', text: '' }, false, 'Say what to change')).toMatchObject({ text: '', partial: 'Say what to change', typed: false });
    expect(nextWords(null, { op: 'live', text: 'See you' }, false)).toMatchObject({ text: 'See you', typed: false });
    expect(nextWords(typed, { op: 'live', text: '' }, false)).toBeNull();
    expect(nextWords(typed, { op: 'live', text: '', typed: true }, false)).toBeNull();
  });
  it('the end of the last words leaves a take that began since', () => {
    const now: LiveWords = { text: 'Make', partial: '', typed: false };
    const held: LiveWords = { text: 'Make it four', partial: '', typed: true, held: true };
    expect(nextWords(now, { op: 'live', text: '', typed: true }, false)).toBe(now);
    expect(nextWords(held, { op: 'live', text: '', typed: true, now: true }, false)).toBe(held);
  });
  it('words that were copied, not typed, go too when their time is over', () => {
    const copied = nextWords(null, { op: 'live', text: 'See you', typed: false, held: true }, false)!;
    expect(copied).toMatchObject({ text: 'See you', held: true });
    expect(nextWords(copied, { op: 'live', text: '', typed: true, held: true }, false)).toBeNull();
    // …not what went in after all once GNOME allowed it, which has its own time
    expect(nextWords(typed, { op: 'live', text: '', typed: true, held: true }, false)).toBe(typed);
  });
  it('Edit beside them outlasts their own time, not the next key', () => {
    expect(nextWords(offered, { op: 'live', text: '', typed: true }, false)).toBe(offered);
    expect(nextWords(offered, { op: 'live', text: '', typed: true, now: true }, true)).toBeNull();
    // a click somewhere: perhaps on the button itself (Linux can't tell)
    expect(nextWords(offered, { op: 'live', text: '', typed: true, now: false }, true)).toBe(offered);
    expect(nextWords(offered, { op: 'live', text: '', typed: true, now: false }, false)).toBeNull();
  });
});

describe('what a voice edit changed', () => {
  const line = (lang: string, c: { old: string; new: string; n: number }) => {
    const i = createI18n({ en: EN, 'zh-Hans': ZH }, lang);
    return changeLine(c, i.t, i.plural);
  };
  it('is named', () => {
    expect(line('en', { old: 'three', new: 'four', n: 1 })).toBe('three → four');
    expect(line('zh-Hans', { old: '三点', new: '四点', n: 3 })).toBe('三点 → 四点 · 3 处改动');
    expect(line('en', { old: '', new: 'please', n: 1 })).toBe('Added “please”');
    expect(line('zh-Hans', { old: '那个', new: '', n: 2 })).toBe('已删除“那个” · 2 处改动');
  });
});
