import { describe, expect, it } from 'vitest';
import { wrapCaptionLines } from '../src/caption';

const CJK_RE = /[\u3000-\u9fff\uac00-\ud7af\uf900-\ufaff\uff00-\uffef]/;
// Simple deterministic width model: 30 px per CJK glyph, 16 px per ASCII/other codepoint (1264 px screenshot -> ~1210 px usable).
const measure = (s: string) => Array.from(s).reduce((w, ch) => w + (CJK_RE.test(ch) ? 30 : 16), 0);

describe('wrapCaptionLines', () => {
  it('wraps long Chinese text containing half-width digits without clipping (#158)', () => {
    const note =
      '我想核对下面这5个项目，请把每个项目的名称和说明都完整写出来，方便大家在同一张图片里看到全部内容，并且逐项核对有没有遗漏，最后再把这句话放在段落末尾作为标记。';
    const maxWidth = 1264 - 2 * 27; // w=1264, font=30, pad=27 -> 1210 px
    const lines = wrapCaptionLines(note, maxWidth, measure);

    expect(lines.length).toBeGreaterThan(1);
    expect(lines.join('')).toBe(note);
    // Does not break prematurely right before the digit "5"
    expect(lines[0]).toContain('这5个项目');
    expect(lines[lines.length - 1]).toContain('作为标记。');
    for (const line of lines) {
      expect(measure(line)).toBeLessThanOrEqual(maxWidth);
    }
  });

  it('keeps English words intact while allowing CJK around them to wrap naturally', () => {
    const note = '请在CodexBar和Orca里检查status状态，然后打开Settings页面确认。';
    const maxWidth = 300;
    const lines = wrapCaptionLines(note, maxWidth, measure);

    expect(lines.join('')).toBe(note);
    expect(lines.some((l) => l.includes('CodexBar'))).toBe(true);
    expect(lines.some((l) => l.includes('Settings'))).toBe(true);
    for (const line of lines) {
      expect(measure(line)).toBeLessThanOrEqual(maxWidth);
    }
  });

  it('preserves spaces between CJK segments and wraps English sentences at spaces', () => {
    const lines = wrapCaptionLines('中文 后面 hello world again', 180, measure);
    expect(lines.join(' ').replace(/\s+/g, ' ')).toBe('中文 后面 hello world again');
    for (const line of lines) {
      expect(measure(line)).toBeLessThanOrEqual(180);
    }
  });

  it('breaks overlong unbroken non-CJK tokens such as URLs without exceeding maxWidth', () => {
    const url = 'https://github.com/AGIHunt/blurt/blob/v1.2.2/web/apps/overlays/src/island.ts#L2176-L2196';
    const maxWidth = 240;
    const lines = wrapCaptionLines(`参考 ${url}`, maxWidth, measure);

    expect(lines.length).toBeGreaterThan(3);
    expect(lines.join('')).toBe(`参考${url}`);
    for (const line of lines) {
      expect(measure(line)).toBeLessThanOrEqual(maxWidth);
    }
  });

  it('handles CRLF paragraphs, blank lines, and surrogate-pair emoji safely', () => {
    const note = '第一行\r\n\r\n第二行🎉🚀结束';
    const lines = wrapCaptionLines(note, 160, measure);
    expect(lines[0]).toBe('第一行');
    expect(lines[1]).toBe('');
    expect(lines.slice(2).join('')).toBe('第二行🎉🚀结束');
    for (const line of lines) {
      expect(measure(line)).toBeLessThanOrEqual(160);
    }
  });
});
