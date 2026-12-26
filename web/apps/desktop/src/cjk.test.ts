import { describe, expect, it } from 'vitest';
import { cjkBreaks } from './cjk';

describe('where a Chinese line may break', () => {
  it('after punctuation, not beside a key\'s name', () => {
    expect(cjkBreaks('按 Menu 开始说话，再按一下结束。听写记录会显示在此处。')).toBe('按\u00a0Menu\u00a0开始说话，\u200b再按一下结束。\u200b听写记录会显示在此处。');
    expect(cjkBreaks('点击“添加。”再试')).toBe('点击“添加。”再试');
  });
  it('English as it was', () => {
    expect(cjkBreaks('Press Menu and speak, then press it again.')).toBe('Press Menu and speak, then press it again.');
  });
});
