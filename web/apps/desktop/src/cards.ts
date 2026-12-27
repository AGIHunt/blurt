// A card's words on Home and the Cards page: a spoken note that has none says why, and can be heard again (the island's
// `wordless`, the Mac's CardNote.Status).
import type { CardInfo } from './api';

/** What stands in place of the words (a string's key), and whether Retry Transcription helps. null: it has words, or nothing was said. */
export function wordless(c: Pick<CardInfo, 'text' | 'words'>): { key: string; retry: boolean } | null {
  if (c.text || !c.words) return null;
  if (c.words === 'waiting') return { key: 'cards.transcribing', retry: false };
  return { key: c.words === 'none' ? 'cards.no_words' : 'cards.transcribe_failed', retry: true };
}
