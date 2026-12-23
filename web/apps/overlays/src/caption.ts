/** Where each line of `text` starts and ends, by how far down its characters were laid out (`topOf`, px): a character more than
 *  half a line below the line's first one starts the next. A line break ends its line and isn't in it. */
export function linesByTop(text: string, topOf: (from: number, to: number) => number | null, lineHeight: number): string[] {
  const lines: string[] = [];
  let line = '';
  let top: number | null = null;
  let at = 0;
  for (const ch of text) {
    const from = at;
    at += ch.length;
    if (ch === '\n') {
      lines.push(line.trimEnd());
      line = '';
      top = null;
      continue;
    }
    const y = topOf(from, at);
    if (y !== null && top !== null && y > top + lineHeight / 2) {
      lines.push(line.trimEnd());
      line = '';
      top = y;
    }
    top ??= y;
    line += ch;
  }
  lines.push(line.trimEnd());
  return lines;
}

/** `text` as the browser breaks it in `width` px of `font` (a canvas font). A canvas draws one line and wraps nothing, so the page
 *  lays the text out once, out of sight, and says where its lines are. Words stay whole where they fit (the browser's own idea of
 *  a word: Intl.Segmenter), the rest is its line breaking: every language by its rules, none of ours. */
export function captionLines(text: string, width: number, font: string): string[] {
  const lineHeight = 100; // px, whatever the font's: only which line a character is on counts
  const box = document.createElement('div');
  box.style.cssText =
    'all: initial; position: fixed; left: 0; top: 0; visibility: hidden; pointer-events: none; white-space: pre-wrap; overflow-wrap: anywhere';
  box.style.font = font;
  box.style.lineHeight = `${lineHeight}px`;
  box.style.width = `${width}px`;
  const all = text.replace(/\r\n?/g, '\n');
  const nodes: { at: number; node: Text }[] = [];
  const words: HTMLElement[] = [];
  for (const { segment, index, isWordLike } of new Intl.Segmenter(undefined, { granularity: 'word' }).segment(all)) {
    const node = document.createTextNode(segment);
    nodes.push({ at: index, node });
    if (!isWordLike) {
      box.append(node);
      continue;
    }
    const word = document.createElement('span');
    word.style.whiteSpace = 'nowrap';
    word.append(node);
    box.append(word);
    words.push(word);
  }
  document.body.append(box);
  try {
    const long = words.filter((w) => w.getBoundingClientRect().width > width);
    for (const w of long) w.style.whiteSpace = ''; // longer than a line: broken where it must
    const range = document.createRange();
    let i = 0;
    return linesByTop(all, (from, to) => {
      while (i + 1 < nodes.length && nodes[i + 1].at <= from) i++;
      const { at, node } = nodes[i];
      range.setStart(node, from - at);
      range.setEnd(node, Math.min(to - at, node.length));
      const r = range.getClientRects();
      return r.length ? r[r.length - 1].top : null;
    }, lineHeight);
  } finally {
    box.remove();
  }
}
