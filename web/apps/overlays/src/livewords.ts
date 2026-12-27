/** The words under the island (island.ts draws them): what is up after an op, and the row of buttons a voice edit puts under them. */
import type { IslandOp } from './host';

export interface LiveWords {
  text: string;
  partial: string;
  /** these went in, or (`held`) are a voice edit's instruction, whole */
  typed: boolean;
  held?: boolean;
  /** 修改 beside the words that went in: its key, and how long it is up */
  offer?: { key: string | null; ms: number };
}

/** A voice edit's row: Cancel and its key, and Done with its own while it listens. */
export interface LiveFoot {
  /** null: no key does it here, the button does */
  cancel: string | null;
  done: { key: string | null } | null;
}

/** `overOffer`: the pointer is on the button beside the words. `hint`: the op's hint in the user's language. */
export function nextWords(cur: LiveWords | null, op: Extract<IslandOp, { op: 'live' }>, overOffer: boolean, hint = ''): LiveWords | null {
  const partial = op.partial || hint;
  if (op.text || partial) {
    return { text: op.text, partial, typed: !!op.typed || !!op.held, held: op.held, offer: op.offer };
  }
  // the end of what was typed isn't the end of a take that began since
  if (op.typed) {
    // (`held` here: it is the end of words that weren't typed, a copied take's)
    if (!cur?.typed || !!cur.held !== !!op.held) return cur;
    if (cur.offer && (op.now === undefined || (!op.now && overOffer))) return cur;
  }
  return null;
}

/** What a voice edit changed: “三点 → 四点”, “Added “…””, and how many when there are more. */
export function changeLine(
  c: { old: string; new: string; n: number },
  t: (key: string, vars?: Record<string, string>) => string,
  plural: (key: string, n: number) => string,
): string {
  const one = c.old && c.new ? `${c.old} → ${c.new}` : c.old ? t('dictation.edit.removed', { text: c.old }) : t('dictation.edit.added', { text: c.new });
  return c.n > 1 ? `${one} · ${plural('dictation.edit.changes', c.n)}` : one;
}
