import { describe, expect, it } from 'vitest';
import { found, homeKeys, walk } from './home';

describe('Home', () => {
  it('shows a key only while its feature is on', () => {
    expect(homeKeys(new Set()).map((k) => k.id)).toEqual(['dictation', 'snap', 'voice', 'text', 'translate', 'record']);
    expect(homeKeys(new Set(['cards', 'recording'])).map((k) => k.id)).toEqual(['dictation', 'text', 'translate']);
  });

  it('finds what has every word, wherever it is', () => {
    expect(found('csv edge', 'The export to CSV fails', null, 'Microsoft Edge')).toBe(true);
    expect(found('csv chrome', 'The export to CSV fails', 'Microsoft Edge')).toBe(false);
    expect(found('  ', 'anything')).toBe(true);
  });

  it('walks line by line and never wraps', () => {
    const keys = ['key:dictation', 'key:snap'];
    const below = ['fix:keys', 'row:a', 'row:b', 'link:cards'];
    const go = (from: string | null, dir: 'up' | 'down' | 'left' | 'right') => walk(keys, below, from, dir);
    expect(go(null, 'down')).toBe('row:a'); // the newest row, not the line that says a key is taken
    expect(go(null, 'up')).toBe('link:cards');
    expect(go('key:snap', 'down')).toBe('fix:keys');
    expect(go('fix:keys', 'up')).toBe('key:dictation');
    expect(go('row:b', 'down')).toBe('link:cards');
    expect(go('link:cards', 'down')).toBe('link:cards');
    expect(go('key:dictation', 'up')).toBe('key:dictation');
    expect(go('key:dictation', 'right')).toBe('key:snap');
    expect(go('key:snap', 'right')).toBe('key:snap');
    expect(go('row:a', 'left')).toBe('row:a');
    expect(walk([], [], null, 'down')).toBeNull();
  });
});
