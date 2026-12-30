import { describe, expect, it } from 'vitest';
import type { AppStatus } from './api';
import { boundKeyName } from './dictkey';
import { setArguments, textIn } from './settings/catalog';

const status = (o: Partial<AppStatus>) => ({ platform: 'gnome', ...o }) as AppStatus;
const cfg = (key: string) => ({ record: { dictation: { key } } });

describe('the key that dictates', () => {
  it('is the settings’ own where Blurt reads the keyboard', () => {
    expect(boundKeyName(status({ platform: 'win', dictation_keys: 'hook' }), {})).toBe('Right Alt');
    expect(boundKeyName(status({ dictation_keys: 'evdev' }), cfg('right_control'))).toBe('Right Ctrl');
    expect(boundKeyName(status({ dictation_keys: 'evdev' }), cfg('ctrl+Space'))).toBe('Ctrl+Space');
  });

  it('is GNOME’s shortcut where that is the key, whatever the settings say; none until it is bound', () => {
    expect(boundKeyName(status({ dictation_keys: 'portal', dictation_key: 'Menu' }), cfg('right_option'))).toBe('Menu');
    expect(boundKeyName(status({ dictation_keys: 'portal', dictation_key: null }), cfg('right_option'))).toBe('');
  });
});

describe('a line that names a shortcut', () => {
  it('has another to read when none is set', () => {
    setArguments((k) => (k === 'feature.dictation.what' ? 'speech.purpose.dictation.detail' : undefined));
    expect(textIn('feature.dictation.what', 'en')).toBe('Types what you say at the cursor.');
    setArguments((k) => (k === 'feature.dictation.what' ? { a: 'Menu' } : undefined));
    expect(textIn('feature.dictation.what', 'en')).toContain('Menu');
    setArguments(() => undefined);
  });
});
