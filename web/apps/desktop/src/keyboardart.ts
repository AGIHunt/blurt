// The first run's keyboard (docs/design/system.md §3.4; the Mac's KeyboardPage.swift): the picture's faces, and what is
// printed on them. No React here (keyboardart.test.ts). The pictures are rendered by assets/brand/keyboard/keyboard.py.
import art from './keyboard/keyboard.json';

export type Point = readonly number[];
export interface KeyArt { top: Point[]; pressed: Point[]; box: number[] }
export const ART = art as { size: number[]; screen: Point[]; keys: Record<string, KeyArt> };

/** The drawn keys: the cap in the picture and the shortcut it is (a config name; "dictation" for the long one). */
export const DRAWN: readonly { cap: string; id: string }[] = [
  { cap: 'fn', id: 'dictation' },
  { cap: 'A', id: 'snap' },
  { cap: 'V', id: 'voice' },
  { cap: 'C', id: 'text' },
  { cap: 'T', id: 'translate' },
  { cap: 'R', id: 'record' },
];

/** How far a key is down, in per cent: the picture's three stages. */
export type Depth = 0 | 40 | 100;

export const faceAt = (k: KeyArt, d: Depth): Point[] => k.top.map((t, i) => [t[0] + ((k.pressed[i][0] - t[0]) * d) / 100, t[1] + ((k.pressed[i][1] - t[1]) * d) / 100]);

/** The projective map from a w × h rectangle (origin top left) onto four corners (top left, top right, bottom right,
 *  bottom left), as CSS wants it (the Mac's BlurtCore QuadMap). null when they don't make a face. */
export function quadMatrix(w: number, h: number, p: Point[]): number[] | null {
  if (p.length !== 4 || w <= 0 || h <= 0) return null;
  const [x1, x2, x3] = [p[1][0] - p[2][0], p[3][0] - p[2][0], p[0][0] - p[1][0] + p[2][0] - p[3][0]];
  const [y1, y2, y3] = [p[1][1] - p[2][1], p[3][1] - p[2][1], p[0][1] - p[1][1] + p[2][1] - p[3][1]];
  const det = x1 * y2 - x2 * y1;
  if (Math.abs(det) < 1e-6) return null;
  const g = (x3 * y2 - x2 * y3) / det;
  const k = (x1 * y3 - x3 * y1) / det;
  const [a, d] = [(p[1][0] - p[0][0] + g * p[1][0]) / w, (p[1][1] - p[0][1] + g * p[1][1]) / w];
  const [b, e] = [(p[3][0] - p[0][0] + k * p[3][0]) / h, (p[3][1] - p[0][1] + k * p[3][1]) / h];
  return [a, d, 0, g / w, b, e, 0, k / h, 0, 0, 1, 0, p[0][0], p[0][1], 0, 1];
}

/** Where the map puts a point (the tests). */
export function through(m: number[], x: number, y: number): [number, number] {
  const w = m[3] * x + m[7] * y + 1;
  return [(m[0] * x + m[4] * y + m[12]) / w, (m[1] * x + m[5] * y + m[13]) / w];
}

/** The modifiers every one of these shortcuts has before one more key ("Alt", "Shift"), or null: then a drawn key has
 *  only its letter on it, as a real one, and the page says what to hold. */
export function sharedModifiers(shortcuts: readonly (readonly string[])[]): string[] | null {
  const set = shortcuts.filter((s) => s.length);
  if (!set.length || set.some((s) => s.length < 2)) return null;
  const mods = set[0].slice(0, -1);
  return set.every((s) => s.length === mods.length + 1 && mods.every((m, i) => s[i] === m)) ? mods : null;
}

/** What is printed over a drawn key's name. */
export const printed = (keys: readonly string[], shared: readonly string[] | null): string => (shared && keys.length ? keys[keys.length - 1] : keys.join('+'));
