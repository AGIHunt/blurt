// Playing a dictation's recording in the history: what plays, where, and what stops it (the Mac's BlurtCore
// DictationPlayback). Pure — components/DictationPlayer.tsx makes an <audio> follow `audible`, `position` and `speed`.
// Tested with the Mac's cases: tests/fixtures/dictation_playback.json.
//
//   • one recording at a time: the selected dictation's. Another one selected, the page or its window gone: it stops,
//     and the next one starts at its beginning. Nothing starts by itself.
//   • a microphone in use (a dictation, a voice note, a recording) pauses it and keeps it from starting, so the recording
//     is never heard by the mic. It doesn't go on by itself afterwards; the place is kept.
//   • while the bar is dragged it is silent, and goes on from where it is let go when it was playing.

/** What can be played: the dictation and its recording. */
export interface Source {
  id: string;
  file: string;
  duration: number;
}

export interface Playback {
  source: Source | null;
  /** the button shows Pause: it plays, or will again when the bar is let go */
  playing: boolean;
  position: number;
  dragging: boolean;
  micInUse: boolean;
  speed: number;
}

export const SPEEDS = [1, 1.5];
/** "1×", "1.5×": the same in every language */
export const speedLabel = (s: number) => `${s}×`;

export const idle = (speed?: unknown): Playback => ({
  source: null, playing: false, position: 0, dragging: false, micInUse: false, speed: SPEEDS.includes(speed as number) ? (speed as number) : 1,
});

/** Sound comes out now. */
export const audible = (p: Playback) => p.playing && !p.dragging;
export const canPlay = (p: Playback) => !!p.source && !p.micInUse;

const stopped = { playing: false, dragging: false, position: 0 };
const clamp = (p: Playback, t: number) => Math.min(Math.max(0, t), p.source?.duration ?? 0);

/** The dictation the page shows (null: none, several, or one without a recording). The same one again — the list was
 *  read again while it plays — changes nothing. */
export const show = (p: Playback, s: Source | null): Playback =>
  s?.id === p.source?.id && s?.file === p.source?.file ? p : { ...p, ...stopped, source: s };

/** How long it is, once the file says so. */
export const lasts = (p: Playback, duration: number): Playback => (p.source && duration > 0 ? { ...p, source: { ...p.source, duration } } : p);

/** The button, or Space. */
export function toggle(p: Playback): Playback {
  if (p.playing) return { ...p, playing: false };
  if (!canPlay(p)) return p;
  // at its end: from the beginning
  return { ...p, playing: true, position: p.position >= p.source!.duration - 0.05 ? 0 : p.position };
}

/** The page or the window is gone: silent, and back at the beginning. */
export const stop = (p: Playback): Playback => ({ ...p, ...stopped });

/** It played to its end: ready to be played again. */
export const finished = (p: Playback): Playback => (p.dragging ? p : stop(p));

/** Where the sound is now (while it plays; not under the pointer while the bar is dragged). */
export const tick = (p: Playback, t: number): Playback => (audible(p) ? { ...p, position: clamp(p, t) } : p);

export const drag = (p: Playback, t: number): Playback => (p.source ? { ...p, dragging: true, position: clamp(p, t) } : p);

export function endDrag(p: Playback): Playback {
  if (!p.dragging) return p;
  // let go at the end: it is over
  return p.playing && p.position >= p.source!.duration ? stop(p) : { ...p, dragging: false };
}

/** The microphone came into use, or is free again. */
export const mic = (p: Playback, inUse: boolean): Playback => ({ ...p, micInUse: inUse, playing: p.playing && !inUse });

/** What has the keyboard when Space is pressed: the list or nothing in particular, a text field, or another control
 *  (which Space presses). */
export type Focus = 'page' | 'typing' | 'control';

/** Space plays or pauses: alone, never while typing, and only when there is something to play. */
export const takesSpace = (p: Playback, focus: Focus, modifiers: boolean) => !!p.source && focus === 'page' && !modifiers;
