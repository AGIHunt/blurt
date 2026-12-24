// Home's keys and keyboard (components/HomePage.tsx; the Mac's BlurtCore HomeFeed.Walk). No React here (home.test.ts).
import type { Capability, Off } from './capabilities';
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
