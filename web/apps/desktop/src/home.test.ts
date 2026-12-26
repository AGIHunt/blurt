import { describe, expect, it } from 'vitest';
import { FEED_LIMIT, mergeFeed, type FeedEntry } from './capabilities';
import { closing, drawnKeys, found, homeKeys, keyNote, notAdded, opens, unboundText, walk } from './home';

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

  it('opens a row with a double click or Enter, and never starts what costs something', () => {
    for (const sub of ['unorganised', 'organised', 'failed', 'organising']) expect(opens({ kind: 'recording', sub }), sub).toBe('recording');
    expect(opens({ kind: 'item', sub: 'issue' })).toBe('item');
    expect(opens({ kind: 'dictation' })).toBe('copy');
    expect(opens({ kind: 'dictation', sub: 'failed' })).toBe('dictation'); // (Retry hears it again: the button's)
    expect(opens({ kind: 'card', sub: 'shot' })).toBe('copy');
    expect(opens({ kind: 'screen_text', sub: 'copy' })).toBe('copy');
  });

  it('says when a search found more than it shows', () => {
    const rows = (kind: FeedEntry['kind'], n: number, from: number): FeedEntry[] => Array.from({ length: n }, (_, i) => ({ kind, key: `${kind}${i}`, time: from - i, source: '', text: '' }));
    const feed = mergeFeed({ dictations: rows('dictation', FEED_LIMIT + 1, 2000), cards: rows('card', 2, 5000), recordings: rows('recording', 3, 4000), items: rows('item', 1, 3000) }, new Set());
    expect(feed.entries).toHaveLength(FEED_LIMIT);
    expect(closing(feed, true)).toEqual(['dictation']);
    expect(closing(feed, false)).toEqual(['dictation', 'card', 'item']); // (recordings have no page of their own)
    expect(closing(mergeFeed({ dictations: rows('dictation', 2, 10), cards: [], recordings: [], items: [] }, new Set()), true)).toEqual([]);
    // recordings are found whole: they have no page to show the rest on
    const old = mergeFeed({ dictations: rows('dictation', FEED_LIMIT + 5, 5000), cards: [], recordings: rows('recording', 3, 100), items: [] }, new Set(), FEED_LIMIT, ['recording']);
    expect(old.entries.filter((e) => e.kind === 'recording')).toHaveLength(3);
    expect(closing(old, true)).toEqual(['dictation']);
  });

  it('draws only the shortcuts that work', () => {
    const row = (action: string, label: string, result: 'ok' | 'portal' | 'pending' | 'unbound' | 'manual' | 'taken' | 'off') => ({ action, spec: result === 'off' ? 'off' : 'opt+shift+x', label, result });
    const drawn = (result: Parameters<typeof row>[2]) => drawnKeys(new Set(['recording']), [row('snap', 'Alt+Shift+A', result)], ['Menu']).find((k) => k.id === 'snap')!.keys;
    expect(drawn('ok')).toEqual(['Alt', 'Shift', 'A']);
    expect(drawn('portal')).toEqual(['Alt', 'Shift', 'A']);
    for (const r of ['manual', 'pending', 'unbound', 'taken', 'off'] as const) expect(drawn(r), r).toEqual([]);
    const all = drawnKeys(new Set(['recording']), [], []);
    expect(all.map((k) => k.id)).toEqual(['dictation', 'snap', 'voice', 'text', 'translate']);
    expect(all[0].keys).toEqual([]); // no key dictates yet: nothing is printed on it
  });

  it('says that GNOME has no shortcuts only for those on the page', () => {
    const row = (action: string, result: 'portal' | 'pending' | 'unbound') => ({ action, result });
    expect(notAdded(new Set(), [row('snap', 'unbound')])).toBe(true);
    expect(notAdded(new Set(), [row('menu', 'unbound')])).toBe(true);
    expect(notAdded(new Set(), [row('snap', 'portal'), row('voice', 'pending')])).toBe(false);
    expect(notAdded(new Set(['cards']), [row('snap', 'unbound')])).toBe(false);
    expect(unboundText([row('snap', 'unbound'), row('voice', 'unbound')])).toBe('home.keys.unbound');
    expect(unboundText([row('snap', 'unbound'), row('voice', 'portal')])).toBe('home.keys.some_unbound');
  });

  it('says that a shortcut works in any app only when there is one', () => {
    const o = { canTranslate: true, later: false, ready: true };
    expect(keyNote('snap', ['Alt', 'Shift', 'A'], o)).toBe('welcome.keys.works');
    expect(keyNote('snap', ['Alt', 'Shift', 'A'], { ...o, ready: false })).toBe('welcome.keys.only_here');
    expect(keyNote('snap', [], o)).toBeNull();
    expect(keyNote('translate', [], { ...o, canTranslate: false })).toBe('welcome.keys.translate_needs');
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
