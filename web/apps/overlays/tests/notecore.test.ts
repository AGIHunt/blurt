// The Mac's BlurtCore tests for the snap note's rules (NoteKeysTests, InkTests, CaptureRulesTests, AssignmentTests),
// on the TypeScript port the Windows bubble uses.
import { describe, expect, it } from 'vitest';
import {
  InkStroke,
  clock,
  dragShape,
  filterPlaces,
  inkFit,
  inkWidth,
  kindForDigit,
  merged,
  editApply,
  noteAction,
  placeChoices,
  shapePoints,
  snapTool,
  takenNote,
  goesOnFromWords,
  settle,
  strokeOf,
  takesWords,
  NoteJoin,
  type Box,
  type JoinSide,
  type KeyState,
} from '../src/notecore';

const st = (o: Partial<KeyState> = {}): KeyState => ({
  mode: 'fresh',
  voice: 'none',
  typed: '',
  composing: false,
  picking: false,
  pickingKind: false,
  ...o,
});

describe('NoteKeys', () => {
  it('↩ commits in every state', () => {
    for (const mode of ['fresh', 'edit', 'recording'] as const)
      for (const voice of ['none', 'listening', 'words'] as const)
        expect(noteAction({ k: 'return' }, st({ mode, voice, typed: 'x' }))).toEqual({ a: 'commit' });
  });
  it('Tab takes the grey words, else opens the places', () => {
    expect(noteAction({ k: 'tab' }, st({ voice: 'words' }))).toEqual({ a: 'takeWords', newLine: false });
    expect(noteAction({ k: 'tab' }, st({ voice: 'listening' }))).toEqual({ a: 'openPlaces' });
    expect(noteAction({ k: 'tab' }, st({ voice: 'words', typed: 'typed over' }))).toEqual({ a: 'openPlaces' });
    expect(noteAction({ k: 'tab' }, st({ mode: 'edit', voice: 'words' }))).toEqual({ a: 'takeWords', newLine: false });
    expect(noteAction({ k: 'tab' }, st({ mode: 'recording' }))).toEqual({ a: 'pass' });
  });
  it('⇧↩ breaks the line; over grey words takes them first; on an empty fresh note does nothing', () => {
    expect(noteAction({ k: 'shiftReturn' }, st({ typed: 'a' }))).toEqual({ a: 'newLine' });
    expect(noteAction({ k: 'shiftReturn' }, st({ voice: 'words' }))).toEqual({ a: 'takeWords', newLine: true });
    expect(noteAction({ k: 'shiftReturn' }, st())).toEqual({ a: 'ignore' });
    expect(noteAction({ k: 'shiftReturn' }, st({ mode: 'edit' }))).toEqual({ a: 'newLine' });
  });
  it('text beside the words joins them; before speaking it is a typed note; elsewhere just typing', () => {
    expect(noteAction({ k: 'typing' }, st({ voice: 'words' }))).toEqual({ a: 'joinWords' });
    expect(noteAction({ k: 'typing' }, st({ voice: 'listening' }))).toEqual({ a: 'typedNote' });
    expect(noteAction({ k: 'typing' }, st())).toEqual({ a: 'pass' });
    expect(noteAction({ k: 'typing' }, st({ mode: 'edit', voice: 'words' }))).toEqual({ a: 'pass' });
  });
  it('any other key goes on from the words heard: they are taken first, as with Tab', () => {
    expect(goesOnFromWords(st({ voice: 'words' }))).toBe(true);
    expect(goesOnFromWords(st({ voice: 'listening' }))).toBe(false);
    expect(goesOnFromWords(st({ voice: 'words', typed: 'x' }))).toBe(false);
    expect(goesOnFromWords(st({ voice: 'words', composing: true }))).toBe(false);
    expect(goesOnFromWords(st({ mode: 'edit', voice: 'words' }))).toBe(false);
    expect(goesOnFromWords(st({ voice: 'words', picking: true }))).toBe(false);
    expect(goesOnFromWords(st({ voice: 'words', pickingKind: true }))).toBe(true); // into the note under the type list
  });
  it('a key that writes takes the words, one that means nothing to a text goes on listening', () => {
    const k = (key: string, o: { ctrlKey?: boolean; altKey?: boolean; metaKey?: boolean } = {}) => strokeOf({ key, ctrlKey: false, altKey: false, metaKey: false, ...o });
    for (const key of ['a', '。', ' ', 'Dead', 'Process', 'Unidentified']) expect(k(key), key).toBe('inserts');
    expect(k('@', { ctrlKey: true, altKey: true })).toBe('inserts'); // AltGr
    for (const key of ['Backspace', 'Delete', 'ArrowLeft', 'Home']) expect(k(key), key).toBe('edits');
    expect(k('a', { ctrlKey: true })).toBe('edits');
    for (const key of ['Shift', 'Control', 'F5', 'CapsLock']) expect(k(key), key).toBe('other');
    expect(k('z', { ctrlKey: true })).toBe('other'); // a pen stroke undone, the mic still on
    expect(k('v', { metaKey: true })).toBe('other');
    // said, but not on the screen yet: text takes the words all the same, ⌫ has nothing to work on
    const s = st({ voice: 'words' });
    expect([takesWords(s, 'inserts', false), takesWords(s, 'edits', false), takesWords(s, 'edits', true), takesWords(s, 'other', true)]).toEqual([true, false, true, false]);
    expect(takesWords(st({ voice: 'listening' }), 'inserts', false)).toBe(false);
  });
  it('Esc: typed text first, then the snap', () => {
    expect(noteAction({ k: 'escape' }, st({ typed: 'x' }))).toEqual({ a: 'clearText' });
    expect(noteAction({ k: 'escape' }, st({ typed: '  ' }))).toEqual({ a: 'close' });
    expect(noteAction({ k: 'escape' }, st({ mode: 'edit', typed: 'x' }))).toEqual({ a: 'close' });
  });
  it('an input method keeps its keys, Ctrl+digits too', () => {
    for (const k of ['return', 'tab', 'escape', 'shiftReturn'] as const) expect(noteAction({ k }, st({ composing: true }))).toEqual({ a: 'pass' });
    expect(noteAction({ k: 'command', d: 1 }, st({ composing: true }))).toEqual({ a: 'pass' });
  });
  it('the place list keeps its keys but Esc', () => {
    expect(noteAction({ k: 'escape' }, st({ picking: true }))).toEqual({ a: 'closePlaces' });
    expect(noteAction({ k: 'return' }, st({ picking: true }))).toEqual({ a: 'pass' });
    expect(noteAction({ k: 'down' }, st({ picking: true }))).toEqual({ a: 'pass' });
  });
  it('Ctrl+1–4 set the type, Ctrl+0 clears it, in every mode and with either list open; 5–9 are not the bubble’s', () => {
    expect(noteAction({ k: 'command', d: 1 }, st())).toEqual({ a: 'setKind', kind: 'issue' });
    expect(noteAction({ k: 'command', d: 4 }, st({ mode: 'recording' }))).toEqual({ a: 'setKind', kind: 'task' });
    expect(noteAction({ k: 'command', d: 0 }, st({ picking: true }))).toEqual({ a: 'setKind', kind: null });
    expect(noteAction({ k: 'command', d: 2 }, st({ pickingKind: true }))).toEqual({ a: 'setKind', kind: 'idea' });
    expect(noteAction({ k: 'command', d: 5 }, st())).toEqual({ a: 'pass' });
    expect(kindForDigit(3)).toBe('note');
  });
  it('the type list takes ↑↓ ↩ Esc Tab; typing goes into the note; arrows are the field’s otherwise', () => {
    const p = st({ pickingKind: true });
    expect(noteAction({ k: 'up' }, p)).toEqual({ a: 'moveKind', d: -1 });
    expect(noteAction({ k: 'down' }, p)).toEqual({ a: 'moveKind', d: 1 });
    expect(noteAction({ k: 'return' }, p)).toEqual({ a: 'pickKind' });
    expect(noteAction({ k: 'escape' }, p)).toEqual({ a: 'closeKinds' });
    expect(noteAction({ k: 'tab' }, p)).toEqual({ a: 'closeKinds' });
    expect(noteAction({ k: 'shiftReturn' }, p)).toEqual({ a: 'ignore' });
    expect(noteAction({ k: 'typing' }, st({ pickingKind: true, voice: 'words' }))).toEqual({ a: 'joinWords' });
    expect(noteAction({ k: 'up' }, st())).toEqual({ a: 'pass' });
  });
});

describe('the note’s text', () => {
  it('merges typed and said as the card does', () => {
    expect(merged('fix this', 'the button')).toBe('fix this\nthe button');
    expect(merged('the button is faint', 'button')).toBe('the button is faint');
    expect(merged(null, ' said ')).toBe('said');
    expect(merged(' ', null)).toBeNull();
  });
  it('puts the words heard before what was typed, as they read on', () => {
    const joined = (w: string, typed: string) => settle(w, null, typed, 0, 0)!.text;
    expect(joined('save button', 'too faint')).toBe('save button too faint');
    expect(joined('保存按钮', '太浅')).toBe('保存按钮太浅');
    expect(joined('make the border of', 'Also the Apply button')).toBe('make the border of. Also the Apply button');
    expect(joined('看不见。', '另外按钮太灰')).toBe('看不见。另外按钮太灰');
    expect(joined('the API is slow', 'API keys too')).toBe('the API is slow API keys too');
    expect(joined('make it blue', ', not green')).toBe('make it blue, not green');
  });
  it('leaves what was typed letter for letter, and the caret where it is in it', () => {
    // typed before any word was on the screen: "too |faint " keeps its space at the end
    expect(settle('save button', null, 'too faint ', 4, 4)).toEqual({ text: 'save button too faint ', start: 16, end: 16 });
    expect(settle('save button', null, '', 0, 0)).toEqual({ text: 'save button', start: 11, end: 11 });
    // the final words in place of the live ones, a selection after them kept
    expect(settle('The save button.', 'the save button', 'the save button is faint', 16, 24)).toEqual({ text: 'The save button. is faint', start: 17, end: 25 });
    // inside the words that change: no further than their end
    expect(settle('Save', 'save it', 'save it', 6, 6)).toEqual({ text: 'Save', start: 4, end: 4 });
    // the user changed the words: the field is the note
    expect(settle('The save button.', 'the save button', 'that save button', 0, 0)).toBeNull();
  });
  it('NoteEdit: untouched taken words keep the final words, an edit replaces them', () => {
    expect(takenNote('the save button', 'The save button.', 'the save button')).toEqual({ typed: null, said: 'The save button.' });
    expect(takenNote('the save button', null, 'the save button is faint')).toEqual({ typed: null, said: 'the save button is faint' });
    expect(takenNote('the save button', null, '  ')).toEqual({ typed: null, said: 'the save button' });
  });
});

describe('NoteEdit', () => {
  it('an untouched field keeps the note; an edit of spoken words replaces them; typed text stays typed', () => {
    expect(editApply('fix', 'the button', 'the button', 'fix\nthe button', true, false)).toEqual({ typed: 'fix', said: 'the button' });
    expect(editApply(null, 'the button', 'the button', 'the save button', true, false)).toEqual({ typed: null, said: 'the save button' });
    expect(editApply(null, 'the button', 'the button', ' ', true, false)).toEqual({ typed: null, said: 'the button' });
    expect(editApply('fix', null, null, 'fix it', true, false)).toEqual({ typed: 'fix it', said: null });
  });
  it('a kept re-record: the field is the typed part, the words are to come', () => {
    expect(editApply('fix', 'old words', 'old words', 'fix', false, true)).toEqual({ typed: 'fix', said: null });
  });
  it('a re-record not kept: the words said stay', () => {
    expect(editApply('fix', 'old words', 'old words', 'fix', false, false)).toEqual({ typed: 'fix', said: 'old words' });
  });
});

describe('the pen', () => {
  it('Shift box, Alt ellipse, Shift wins', () => {
    expect(snapTool(true, true)).toBe('box');
    expect(snapTool(false, true)).toBe('ellipse');
    expect(snapTool(false, false)).toBe('free');
  });
  it('a straight stroke snaps to a line, a level one exactly level', () => {
    const pts = Array.from({ length: 20 }, (_, i) => ({ x: i * 5, y: 100 + (i % 2) }));
    const s = inkFit(pts)!;
    expect(s.s).toBe('line');
    if (s.s === 'line') expect(s.b.y).toBe(s.a.y);
  });
  it('a closed loop snaps to an ellipse or a box, a scribble stays', () => {
    const circle = Array.from({ length: 60 }, (_, i) => {
      const a = (i / 59) * 2 * Math.PI;
      return { x: 100 + 50 * Math.cos(a), y: 100 + 30 * Math.sin(a) };
    });
    expect(inkFit(circle)?.s).toBe('ellipse');
    const box: { x: number; y: number }[] = [];
    for (let i = 0; i <= 20; i++) box.push({ x: i * 5, y: 0 });
    for (let i = 0; i <= 20; i++) box.push({ x: 100, y: i * 4 });
    for (let i = 0; i <= 20; i++) box.push({ x: 100 - i * 5, y: 80 });
    for (let i = 0; i <= 20; i++) box.push({ x: 0, y: 80 - i * 4 });
    expect(inkFit(box)?.s).toBe('rect');
    expect(inkFit([{ x: 0, y: 0 }, { x: 3, y: 2 }, { x: 1, y: 4 }])).toBeNull();
  });
  it('a box keeps its corners doubled, an ellipse is 73 points', () => {
    expect(shapePoints(dragShape('box', { x: 0, y: 0 }, { x: 10, y: 10 })!)).toHaveLength(10);
    expect(shapePoints(dragShape('ellipse', { x: 0, y: 0 }, { x: 10, y: 10 })!)).toHaveLength(73);
    expect(dragShape('box', { x: 0, y: 0 }, { x: 2, y: 2 })).toBeNull();
  });
  it('a stroke resting at its end snaps; moving on after a snap is freehand again', () => {
    const s = new InkStroke({ x: 0, y: 0 }, 'free', 0);
    for (let i = 1; i <= 20; i++) s.move({ x: i * 5, y: 0 }, 'free', i * 0.01);
    expect(s.checkRest(0.3)).toBe(false);
    expect(s.checkRest(0.8)).toBe(true);
    expect(s.kind).toBe('line');
    s.move({ x: 140, y: 40 }, 'free', 0.9);
    expect(s.snappedAs).toBeNull();
  });
  it('a tap keeps one point; Shift mid-drag shows a box', () => {
    const t = new InkStroke({ x: 5, y: 5 }, 'free', 0);
    expect(t.kept(2)).toHaveLength(1);
    const b = new InkStroke({ x: 0, y: 0 }, 'free', 0);
    b.move({ x: 50, y: 40 }, 'box', 0.1);
    expect(b.display).toHaveLength(10);
  });
  it('the line is wider on a bigger display', () => {
    expect(inkWidth(700)).toBe(3);
    expect(inkWidth(1080)).toBe(4);
    expect(inkWidth(2160)).toBe(6);
  });
});

describe('NoteJoin', () => {
  const screen = { x: 0, y: 0, w: 1512, h: 944 };
  const note = (sel: Box, height = 78, reserve = 60, held: JoinSide | null = null) => {
    const w = NoteJoin.width(340, sel, screen);
    const p = NoteJoin.place({ w, h: height }, sel, screen, reserve, held);
    return { ...p, w, h: height };
  };
  it('is as wide as its picture and hangs from it, edge on edge', () => {
    expect(note({ x: 200, y: 300, w: 500, h: 300 })).toEqual({ x: 198, y: 600, side: 'below', w: 504, h: 78 });
  });
  it('wider than its picture it stands apart, from the picture\u2019s left edge', () => {
    const small = { x: 600, y: 400, w: 200, h: 120 };
    expect(note(small)).toMatchObject({ x: 598, y: 520 + NoteJoin.gap, w: 340 });
    expect(note({ ...small, y: 780 })).toMatchObject({ side: 'above', y: 780 - NoteJoin.gap - 78 });
    expect(NoteJoin.joins(340, small)).toBe(false);
    expect(NoteJoin.joins(504, { x: 0, y: 0, w: 500, h: 90 })).toBe(true);
  });
  it('under a wide picture it stops at a readable line', () => {
    const w = (sel: number) => NoteJoin.width(340, { x: 0, y: 0, w: sel, h: 400 }, screen);
    expect([w(784), w(936), w(937), w(1400)]).toEqual([788, 940, 780, 780]);
  });
  it('with no room under the picture it stands on it, and stays where it is while it fits', () => {
    expect(note({ x: 200, y: 604, w: 500, h: 300 })).toMatchObject({ side: 'above', y: 604 - 78 });
    const tight = { x: 200, y: 544, w: 500, h: 300 };
    expect(note(tight, 78, 60).side).toBe('above');
    expect(note(tight, 78, 0).side).toBe('below');
    expect(note(tight, 78, 60, 'below').side).toBe('below');
    expect(note(tight, 120, 60, 'below').side).toBe('above');
  });
  it('a picture as tall as the screen has it inside, along the bottom', () => {
    const n = note({ x: 100, y: 4, w: 1300, h: 940 });
    expect(n).toMatchObject({ side: 'inside', x: 750 - 390, y: 944 - 12 - 78 });
  });
  it('stays on the screen', () => {
    const n = note({ x: 1450, y: 384, w: 60, h: 60 });
    expect(n.x + n.w).toBeLessThanOrEqual(1512 - 8);
  });
});

describe('ProjectPick', () => {
  const ps = [
    { id: 'a', name: 'website-refresh', key: 'WR' },
    { id: 'b', name: 'bug-agent', key: 'BA' },
    { id: 'c', name: 'Café notes', key: 'CN' },
    { id: 'd', name: 'abacus', key: 'AB' },
  ];
  it('the key exactly, then names starting with it, a word starting with it, the key starting with it, containing', () => {
    expect(filterPlaces(ps, 'ba').map((p) => p.id)).toEqual(['b', 'd']);
    expect(filterPlaces(ps, 'refresh').map((p) => p.id)).toEqual(['a']);
    expect(filterPlaces(ps, 'cafe').map((p) => p.id)).toEqual(['c']);
    expect(filterPlaces(ps, '').map((p) => p.id)).toEqual(['a', 'b', 'c', 'd']);
  });
  it('Unassigned last, while nothing is typed or its own name matches', () => {
    expect(placeChoices(ps, '', 'Unassigned').at(-1)).toBeNull();
    expect(placeChoices(ps, 'bug', 'Unassigned').includes(null)).toBe(false);
    expect(placeChoices(ps, 'unas', 'Unassigned')).toEqual([null]);
    expect(placeChoices(ps, '', 'Unassigned', 2)).toHaveLength(3);
  });
  it('the running time', () => {
    expect(clock(4.6)).toBe('0:04');
    expect(clock(75)).toBe('1:15');
    expect(clock(3600 + 2 * 60 + 5)).toBe('1:02:05');
    expect(clock(59 * 60 + 59.9)).toBe('59:59');
  });
});
