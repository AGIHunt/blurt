// The Dictation page's player (the Mac's DictationPlayer.swift): the selected dictation's recording on one row under the
// detail's header — Play / Pause (Space on the list), a bar to drag, the time, 1× / 1.5× (app.dictation_play_speed). What
// starts, stops and pauses it is ../playback.ts; here an <audio> follows it. No recording, or its file can't be played: no
// row. It pauses as Blurt starts to listen or record (`mic://use`, `capture://status`).
import { useCallback, useEffect, useRef, useState } from 'react';
import { Icon } from '@blurt/icons';
import { api, fileSrc, listen, type DictationEntry } from '../api';
import { i18n, t } from '../i18n';
import * as P from '../playback';
import { inField } from '../util';
import './dictation-extras.css';

/** The keyboard is on the list or nothing in particular, in a text field, or on another control. */
function focusOf(el: EventTarget | null): P.Focus {
  if (inField(el)) return (el as HTMLInputElement).type === 'range' ? 'control' : 'typing';
  return (el as HTMLElement | null)?.closest?.('button, a, select, [role="menuitem"], [role="tab"]') ? 'control' : 'page';
}

export function DictationPlayer({ entry, speed, blocked }: {
  /** the one dictation the detail shows */
  entry: DictationEntry;
  /** the speed as stored */
  speed: unknown;
  /** a menu or a question is up: Space is its own */
  blocked: boolean;
}) {
  const [p, setP] = useState(() => P.idle(speed));
  const now = useRef(p);
  const audio = useRef<HTMLAudioElement>(null);
  const bytes = useRef<string | null>(null);

  /** The next state, and the sound made to follow it. */
  const change = useCallback((f: (p: P.Playback) => P.Playback) => {
    const was = now.current;
    const is = f(was);
    if (is === was) return;
    now.current = is;
    setP(is);
    const a = audio.current;
    if (!a) return;
    if (P.audible(was) && !P.audible(is)) a.pause();
    if (is.source?.file !== was.source?.file) {
      a.src = is.source ? fileSrc(is.source.file) : '';
    } else if (is.position !== was.position && !is.dragging) a.currentTime = is.position;
    a.playbackRate = is.speed;
    if (P.audible(is) && !P.audible(was)) {
      a.currentTime = is.position;
      a.play().catch(() => change(P.stop));
    }
  }, []);

  const file = entry.audio_path ?? null;
  useEffect(() => {
    change((x) => P.show(x, file ? { id: entry.id, file, duration: entry.duration } : null));
  }, [entry.id, file]);
  // the page, or the window, is gone: silent
  useEffect(() => {
    const hide = () => document.hidden && change(P.stop);
    document.addEventListener('visibilitychange', hide);
    return () => {
      document.removeEventListener('visibilitychange', hide);
      audio.current?.pause();
      if (bytes.current) URL.revokeObjectURL(bytes.current);
    };
  }, []);
  useEffect(() => {
    const ask = () => void api.micInUse().then((on) => change((x) => P.mic(x, on)), () => {});
    ask();
    const off = [
      listen<{ on: boolean }>('mic://use', (e) => change((x) => P.mic(x, e.on))),
      listen<{ ev: string }>('capture://status', (e) => (e.ev === 'started' || e.ev === 'picking' ? change((x) => P.mic(x, true)) : ask())),
    ];
    return () => off.forEach((f) => f());
  }, []);
  // where the sound is, while it plays
  useEffect(() => {
    if (!P.audible(p)) return;
    let h = 0;
    const step = () => {
      const a = audio.current;
      if (a && !a.paused) {
        const at = a.currentTime;
        now.current = P.tick(now.current, at); // the sound's own place: nothing to set back on it
        setP(now.current);
      }
      h = requestAnimationFrame(step);
    };
    h = requestAnimationFrame(step);
    return () => cancelAnimationFrame(h);
  }, [P.audible(p)]);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.key !== ' ' || blocked || document.querySelector('.overlay')) return;
      if (!P.takesSpace(now.current, focusOf(e.target), e.ctrlKey || e.altKey || e.shiftKey || e.metaKey)) return;
      e.preventDefault();
      if (!e.repeat) change(P.toggle);
    };
    window.addEventListener('keydown', key);
    return () => window.removeEventListener('keydown', key);
  }, [blocked]);

  /** The file doesn't play from its address (WebKitGTK's player can't open the app's own addresses): its bytes once, then
   *  no row. */
  const failed = async () => {
    const s = now.current.source;
    const a = audio.current;
    if (!s || !a || a.src === location.href) return;
    if (a.src.startsWith('blob:')) return change((x) => P.show(x, null));
    try {
      const b = await api.dictationAudio(s.file);
      if (now.current.source?.file !== s.file) return;
      if (bytes.current) URL.revokeObjectURL(bytes.current);
      a.src = bytes.current = URL.createObjectURL(new Blob([b], { type: 'audio/wav' }));
      if (P.audible(now.current)) void a.play().catch(() => change(P.stop));
    } catch {
      change((x) => P.show(x, null));
    }
  };

  const clock = (s: number) => i18n().formatDuration(s, 'clock');
  const length = Math.round(p.source?.duration ?? 0);
  const label = t(p.playing ? 'dictation_page.pause' : 'dictation_page.play');
  const next = P.SPEEDS[(P.SPEEDS.indexOf(p.speed) + 1) % P.SPEEDS.length];
  const d = p.source?.duration ?? 0;
  return (
    <>
      <audio ref={audio} preload="metadata" onError={failed} onEnded={() => change(P.finished)}
        onLoadedMetadata={(e) => {
          const s = e.currentTarget.duration;
          if (Number.isFinite(s)) change((x) => P.lasts(x, s));
        }} />
      {p.source && (
        <div className="dict-player" data-testid="dictation-player">
          <button type="button" className="icon-btn dict-play" disabled={p.micInUse} aria-label={label} title={t(p.playing ? 'dictation_page.pause.tip' : 'dictation_page.play.tip')}
            onClick={() => change(P.toggle)}>
            <Icon name={p.playing ? 'pause' : 'play'} size={14} />
          </button>
          <input type="range" className="dict-scrub" min={0} max={d} step="any" value={p.position} aria-label={t('dictation_page.play.position')}
            aria-valuetext={`${clock(Math.min(p.position, length))} / ${clock(length)}`} style={{ '--at': `${d ? (p.position / d) * 100 : 0}%` } as React.CSSProperties}
            onChange={(e) => change((x) => P.drag(x, Number(e.target.value)))}
            onPointerUp={() => change(P.endDrag)} onPointerCancel={() => change(P.endDrag)} onKeyUp={() => change(P.endDrag)} onBlur={() => change(P.endDrag)} />
          <span className="dict-at" aria-hidden="true">{clock(Math.min(Math.floor(p.position), length))} / {clock(length)}</span>
          <button type="button" className="dict-speed" aria-label={t('dictation_page.play.speed')} title={t('dictation_page.play.speed')}
            onClick={() => {
              change((x) => ({ ...x, speed: next }));
              void api.setSettings({ app: { dictation_play_speed: next === 1 ? null : next } }).catch(() => {});
            }}>
            {P.speedLabel(p.speed)}
          </button>
        </div>
      )}
    </>
  );
}
