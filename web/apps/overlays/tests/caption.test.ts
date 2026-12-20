import { describe, expect, it } from 'vitest';
import { linesByTop } from '../src/caption';

// Where lines break is the browser's (captionLines); here only how its answer is read. `rows`: the row of each UTF-16 unit.
const read = (text: string, rows: string) => linesByTop(text, (from) => (rows[from] === '-' ? null : Number(rows[from]) * 100), 100);

describe('linesByTop', () => {
  it('starts a line where the browser did', () => {
    expect(read('这5个项目', '00011')).toEqual(['这5个', '项目']);
    expect(read('a word', '001111')).toEqual(['a', 'word']);
  });

  it('keeps line breaks, blank lines and indents', () => {
    expect(read('one\n\n  two', '000-1222222')).toEqual(['one', '', '  two']);
  });

  it('never cuts an emoji in two, and skips what has no place', () => {
    expect(read('好🎉🚀', '00011')).toEqual(['好🎉', '🚀']);
    expect(read('a\u200bb', '0-0')).toEqual(['a\u200bb']);
  });

  it('a smaller or larger glyph on the same line is the same line', () => {
    const tops = [4, 0, 9, 104];
    expect(linesByTop('aあbc', (from) => tops[from], 100)).toEqual(['aあb', 'c']);
  });
});
