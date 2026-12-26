import { describe, expect, it } from "vitest";
import { keysHtml, keysOf, keyTone, keyTones } from "./key";

describe("a shortcut as keys", () => {
  it("is one key each", () => {
    expect(keysOf("Alt+Shift+A")).toEqual(["Alt", "Shift", "A"]);
    expect(keysOf("Right Alt")).toEqual(["Right Alt"]);
    expect(keysOf(" Ctrl + , ")).toEqual(["Ctrl", ","]);
    expect(keysOf("Ctrl++")).toEqual(["Ctrl", "+"]);
    expect(keysOf("+")).toEqual(["+"]);
    expect(keysOf("⌘⇧⏎")).toEqual(["⌘", "⇧", "⏎"]);
    expect(keysOf("")).toEqual([]);
  });
  it("colours the key, never its modifiers", () => {
    expect(keyTones(["Alt", "Shift", "R"], keyTone("record"))).toEqual(["plain", "plain", "coral"]);
    expect(keyTones(["Right Alt"], keyTone("dictation"))).toEqual(["mint"]);
    expect(keyTone("snap")).toBe("plain");
  });
  it("is escaped as HTML", () => {
    expect(keysHtml("Alt+<", "coral")).toBe('<span class="keycaps"><kbd>Alt</kbd><kbd data-tone="coral">&lt;</kbd></span>');
  });
});
