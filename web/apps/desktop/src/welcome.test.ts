import { describe, expect, it } from 'vitest';
import { stepsFor } from './components/Welcome';
import { DRAWN } from './keyboardart';
import EN from './locales/en.json';
import ZH from './locales/zh-Hans.json';

describe('Welcome', () => {
  it('has dictation steps only where they set it up', () => {
    expect(stepsFor(true)).toEqual(['keys', 'dictation', 'models', 'try']);
    expect(stepsFor(false)).toEqual(['keys']);
  });

  it('has every welcome string in both languages', () => {
    const en = Object.keys(EN).filter((k) => k.startsWith('welcome.'));
    const zh = Object.keys(ZH).filter((k) => k.startsWith('welcome.'));
    expect(en.length).toBeGreaterThan(50);
    expect(zh.sort()).toEqual(en.sort());
    // the keyboard says what each of its keys does
    for (const { id } of DRAWN) {
      expect(EN).toHaveProperty([`home.key.${id}`]);
      if (id !== 'dictation') expect(EN).toHaveProperty([`welcome.keys.${id}`]);
    }
  });
});
