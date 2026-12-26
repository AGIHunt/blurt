// Home's keys and keyboard (components/HomePage.tsx; the Mac's BlurtCore HomeFeed.Walk). No React here (home.test.ts).
import { keysOf } from '@blurt/ui';
import type { HotkeyRow } from './api';
import type { Capability, Feed, FeedEntry, FeedKind, Off } from './capabilities';
import { queryTerms } from './dictation';

/** The row of keys under the search, in order: dictation, then each shortcut, while its feature is on. */
export const HOME_KEYS: readonly { id: string; cap: Capability }[] = [
  { id: 'dictation', cap: 'dictation' },
  { id: 'snap', cap: 'cards' },
  { id: 'voice', cap: 'cards' },
  { id: 'text', cap: 'screen_text' },
  { id: 'translate', cap: 'screen_text' },
  { id: 'record', cap: 'recording' },
];
export const homeKeys = (off: Off) => HOME_KEYS.filter((k) => !off.has(k.cap));

/** Every word of the search is somewhere in these. */
export function found(q: string, ...fields: (string | null | undefined)[]): boolean {
  const hay = fields.filter(Boolean).join('\n').toLowerCase();
  return queryTerms(q).every((w) => hay.includes(w));
}

/** What a double click or Enter does with a row: opens it, or copies what is only text. Never what costs something — an
 *  agent's run, a recording heard again in the cloud: that is the row's button. */
export function opens(e: Pick<FeedEntry, 'kind' | 'sub'>): 'recording' | 'dictation' | 'item' | 'copy' {
  if (e.kind === 'recording' || e.kind === 'item') return e.kind;
  return e.kind === 'dictation' && e.sub === 'failed' ? 'dictation' : 'copy';
}

/** The "Show All …" links that close the timeline: every kind on it; in a search, the kinds it found more of than it
 *  shows. (Recordings have no page of their own: no link of theirs, as on the Mac.) */
export const closing = (feed: Pick<Feed, 'kinds' | 'cut'>, searching: boolean): FeedKind[] =>
  feed.kinds.filter((k) => k !== 'recording' && (!searching || feed.cut.has(k)));

/** The first run's drawn keys: each with the shortcut that works, one string a key; none where nothing is bound to it
 *  (Linux without the shortcuts portal, or before GNOME's question is answered; turned off; another app has it).
 *  `dictation`: its key's own strings. */
export function drawnKeys(off: Off, hotkeys: readonly Pick<HotkeyRow, 'action' | 'spec' | 'label' | 'result'>[], dictation: string[]): { id: string; keys: string[] }[] {
  return homeKeys(off).map(({ id }) => {
    const h = hotkeys.find((x) => x.action === id);
    const works = h && h.spec !== 'off' && h.label && !UNBOUND.has(h.result);
    return { id, keys: id === 'dictation' ? dictation : works ? keysOf(h.label) : [] };
  });
}
/** The line under what a drawn key does: what it still needs, or where it works; none for a key without a shortcut. */
export function keyNote(id: string, keys: readonly string[], o: { canTranslate: boolean; later: boolean; ready: boolean }): string | null {
  if (id === 'translate' && !o.canTranslate) return o.later ? 'welcome.keys.translate_later' : 'welcome.keys.translate_needs';
  return keys.length ? (o.ready ? 'welcome.keys.works' : 'welcome.keys.only_here') : null;
}
const UNBOUND = new Set<string>(['manual', 'pending', 'unbound', 'taken', 'duplicate', 'system', 'invalid']);

/** GNOME was asked for the shortcuts and doesn't have them (its question was closed): one of those on the page isn't there. */
export const notAdded = (off: Off, hotkeys: readonly Pick<HotkeyRow, 'action' | 'result'>[]): boolean =>
  hotkeys.some((h) => h.result === 'unbound' && (h.action === 'menu' || homeKeys(off).some((k) => k.id === h.action)));

/** …and how that is said: none of them, or only some (a feature turned on later, its question answered with Cancel). */
export const unboundText = (hotkeys: readonly Pick<HotkeyRow, 'result'>[]): string =>
  hotkeys.some((h) => h.result === 'portal') ? 'home.keys.some_unbound' : 'home.keys.unbound';

/** Where the arrows go. The page's stops: the keys in one row, then line by line what stands in the way (`fix:`), the
 *  timeline (`row:`) and the links. It never wraps; nothing chosen yet: ↓ the newest row (what the page is for), ↑ the
 *  last line. */
export function walk(keys: readonly string[], below: readonly string[], from: string | null, dir: 'up' | 'down' | 'left' | 'right'): string | null {
  const k = from === null ? -1 : keys.indexOf(from);
  const i = from === null ? -1 : below.indexOf(from);
  if (dir === 'left' || dir === 'right') return k < 0 ? from : keys[k + (dir === 'right' ? 1 : -1)] ?? from;
  const down = dir === 'down';
  if (k < 0 && i < 0) return (down ? below.find((s) => s.startsWith('row:')) ?? below[0] : below[below.length - 1]) ?? keys[0] ?? null;
  if (k >= 0) return down ? below[0] ?? from : from;
  return below[i + (down ? 1 : -1)] ?? (down ? from : keys[0] ?? from);
}
