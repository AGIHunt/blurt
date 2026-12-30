import { describe, expect, it } from 'vitest';
import { wordless } from './cards';

describe('a card without words', () => {
  it('says why, with Retry only where hearing it again helps', () => {
    expect(wordless({ words: 'failed' })).toEqual({ key: 'cards.transcribe_failed', retry: true });
    expect(wordless({ words: 'none' })).toEqual({ key: 'cards.no_words', retry: true });
    expect(wordless({ words: 'waiting' })).toEqual({ key: 'cards.transcribing', retry: false });
  });
  it('is quiet about one that has words, or where nothing was said', () => {
    expect(wordless({ text: 'typed', words: 'failed' })).toBeNull();
    expect(wordless({ text: null })).toBeNull();
  });
});
