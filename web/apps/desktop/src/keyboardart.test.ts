import { describe, expect, it } from 'vitest';
import { ART, DRAWN, faceAt, printed, quadMatrix, sharedModifiers, through } from './keyboardart';

describe('the first run’s keyboard', () => {
  it('lays a flat drawing on a face, corner for corner', () => {
    for (const { cap } of DRAWN) {
      const face = ART.keys[cap].top;
      const m = quadMatrix(100, 100, face)!;
      ([[0, 0], [100, 0], [100, 100], [0, 100]] as const).forEach(([x, y], i) => {
        const [px, py] = through(m, x, y);
        expect(px).toBeCloseTo(face[i][0], 3);
        expect(py).toBeCloseTo(face[i][1], 3);
      });
    }
    expect(quadMatrix(100, 100, [[0, 0], [1, 1], [2, 2], [3, 3]])).toBeNull();
    expect(quadMatrix(100, 100, [[0, 0], [1, 0], [1, 1]])).toBeNull();
  });

  it('moves a face with its key', () => {
    const k = ART.keys.A;
    expect(faceAt(k, 0)).toEqual(k.top.map((p) => [...p]));
    faceAt(k, 100).forEach((p, i) => { expect(p[0]).toBeCloseTo(k.pressed[i][0]); expect(p[1]).toBeCloseTo(k.pressed[i][1]); });
    expect(faceAt(k, 40)[0][1]).toBeGreaterThan(k.top[0][1]);
  });

  it('prints the letter alone while every shortcut has the same modifiers', () => {
    const ours = [['Alt', 'Shift', 'A'], ['Alt', 'Shift', 'V'], []];
    expect(sharedModifiers(ours)).toEqual(['Alt', 'Shift']);
    expect(printed(ours[0], sharedModifiers(ours))).toBe('A');
    expect(printed(ours[2], sharedModifiers(ours))).toBe('');
    const own = [['Alt', 'Shift', 'A'], ['Ctrl', 'F9'], ['Pause']];
    expect(sharedModifiers(own)).toBeNull();
    expect(printed(own[1], null)).toBe('Ctrl+F9');
    expect(sharedModifiers([])).toBeNull();
  });
});
