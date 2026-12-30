// A shortcut as keys (key.css draws one): its label split into one key each, and the colour the key itself has wherever
// it is shown — mint for dictation, coral for recording, the others plain (the Mac's KeyTone).
export type KeyTone = 'plain' | 'white' | 'mint' | 'coral';

/** "Alt+Shift+A" → Alt, Shift, A; the Mac's "⌥⇧A" → ⌥, ⇧, A. "+" can be the key itself: "Ctrl++". */
export function keysOf(label: string): string[] {
  const s = label.trim();
  if (!s) return [];
  const mac = s.match(/^([⌃⌥⇧⌘]+)(.*)$/u);
  if (mac) return [...mac[1], mac[2].trim()].filter(Boolean);
  const plus = s === '+' || s.endsWith('++');
  const keys = (plus ? s.slice(0, -1) : s)
    .split('+')
    .map((k) => k.trim())
    .filter(Boolean);
  return plus ? [...keys, '+'] : keys;
}

/** The tone of an action's key: a shortcut's name in the config ("record"), "dictation" for the dictation key. */
export const keyTone = (action: string): KeyTone => (action === 'record' ? 'coral' : action === 'dictation' || action === 'dictation_key' ? 'mint' : 'plain');

/** Each key's tone: only the last one, the key itself, has the action's. */
export const keyTones = (keys: readonly string[], tone: KeyTone): KeyTone[] => keys.map((_, i) => (i === keys.length - 1 ? tone : 'plain'));

const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);

/** A shortcut as HTML (the overlays; React has <Keys>). */
export function keysHtml(label: string | readonly string[], tone: KeyTone = 'plain'): string {
  const keys = typeof label === 'string' ? keysOf(label) : label;
  const tones = keyTones(keys, tone);
  return `<span class="keycaps">${keys.map((k, i) => `<kbd${tones[i] === 'plain' ? '' : ` data-tone="${tones[i]}"`}>${esc(k)}</kbd>`).join('')}</span>`;
}
