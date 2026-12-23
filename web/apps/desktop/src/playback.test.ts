// playback.ts against the Mac's cases (tests/fixtures/dictation_playback.json; DictationPlaybackTests.swift).
import { describe, expect, it } from 'vitest';
import fixture from '../../../../tests/fixtures/dictation_playback.json';
import * as P from './playback';

const F = fixture as any;

describe('playing a dictation', () => {
  it.each(F.cases as any[])('$case', (c) => {
    let p = P.idle();
    for (const [i, s] of c.steps.entries()) {
      const [op, arg] = s.do;
      p = op === 'show' ? P.show(p, arg && F.sources[arg]) : (P as any)[op](p, arg);
      const now = { playing: p.playing, audible: P.audible(p), position: p.position, canPlay: P.canPlay(p), duration: p.source?.duration };
      for (const k of Object.keys(now)) if (k in s) expect((now as any)[k], `${i} ${s.do}: ${k}`).toBe(s[k]);
    }
  });

  it('keeps its speed from one dictation to the next', () => {
    expect(P.idle().speed).toBe(1);
    expect(P.idle(1.5).speed).toBe(1.5);
    expect(P.idle(3).speed).toBe(1);
    expect(P.idle('fast').speed).toBe(1);
    expect(P.show(P.show(P.idle(1.5), F.sources.a), F.sources.b).speed).toBe(1.5);
    expect(P.speedLabel(1.5)).toBe('1.5×');
  });

  it('takes Space only on the page', () => {
    const p = P.show(P.idle(), F.sources.a);
    expect(P.takesSpace(P.idle(), 'page', false)).toBe(false); // no recording
    expect(P.takesSpace(p, 'page', false)).toBe(true);
    expect(P.takesSpace(p, 'typing', false)).toBe(false);
    expect(P.takesSpace(p, 'control', false)).toBe(false);
    expect(P.takesSpace(p, 'page', true)).toBe(false);
    // while the mic is in use Space is still the player's: nothing plays, and nothing else happens
    expect(P.takesSpace(P.mic(p, true), 'page', false)).toBe(true);
  });
});
