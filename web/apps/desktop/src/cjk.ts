/** Where a Chinese line may break: after its punctuation, never at the space around a Latin word. WebKitGTK takes
 *  `word-break: keep-all` at its word and broke only at that space: "按 Menu" stood on a line of its own. */
export const cjkBreaks = (s: string): string =>
  !/[\u4e00-\u9fff]/.test(s)
    ? s
    : s.replace(/([，。；：？！])(?=[^”’）])/g, '$1\u200b').replace(/([\u4e00-\u9fff]) (?=\w)/g, '$1\u00a0').replace(/(\w) (?=[\u4e00-\u9fff])/g, '$1\u00a0');
