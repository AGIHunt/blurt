const CJK = '\\u3000-\\u9fff\\uac00-\\ud7af\\uf900-\\ufaff\\uff00-\\uffef';
const TOKENS = new RegExp(`[${CJK}][^\\S\\n]*|[^\\s${CJK}]+[^\\S\\n]*|[^\\S\\n]+`, 'g');

function splitLongToken(tok: string, maxWidth: number, measure: (s: string) => number, lines: string[]): string {
  let chunk = '';
  for (const ch of Array.from(tok)) {
    if (chunk && measure(chunk + ch) > maxWidth) {
      lines.push(chunk.trimEnd());
      chunk = ch;
    } else {
      chunk += ch;
    }
  }
  return chunk;
}

/** Wrap caption text to `maxWidth`: CJK characters break individually, non-CJK words stay whole unless wider than a line. */
export function wrapCaptionLines(text: string, maxWidth: number, measure: (s: string) => number): string[] {
  const lines: string[] = [];
  for (const para of text.split(/\r?\n/)) {
    let line = '';
    for (const tok of para.match(TOKENS) ?? ['']) {
      if (maxWidth > 0 && line && measure(line + tok) > maxWidth) {
        lines.push(line.trimEnd());
        const next = tok.trimStart();
        line = measure(next) > maxWidth ? splitLongToken(next, maxWidth, measure, lines) : next;
      } else if (maxWidth > 0 && !line && measure(tok) > maxWidth) {
        line = splitLongToken(tok, maxWidth, measure, lines);
      } else {
        line += tok;
      }
    }
    lines.push(line.trimEnd());
  }
  return lines;
}
