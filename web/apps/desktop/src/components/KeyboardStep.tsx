// The first run's keyboard on Windows and Linux (docs/design/system.md §3.4; the Mac's Onboarding/KeyboardPage.swift):
// the website's six keys, drawn on the first step and the last. Press the real key and the drawn one goes down with it.
// The picture has blank keys (keyboard/, rendered by assets/brand/keyboard); the letters are the user's own shortcuts, in
// their language, laid on the faces (keyboardart.ts).
//   · the dictation key comes from Welcome.tsx (`down`); the other shortcuts from onboarding.rs, which sends them here
//     instead of running them while the page is in front (`onboarding://key`): the page then says what that key does;
//   · a take (`onboarding://take`, `onboarding://level`) shows its time on the small screen and its level in the field,
//     where its words land when it ends;
//   · a click on a drawn key is the key's own press.
// `says`: nothing on this PC can recognise speech yet (a first run before the speech model). The key then only moves.
import { Children, useCallback, useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode, type RefObject } from 'react';
import { keyTone } from '@blurt/ui';
import { Keys } from '@blurt/ui/react';
import { listen } from '../api';
import { keyNote } from '../home';
import { t } from '../i18n';
import './keyboard-step.css';
import { ART, DRAWN, faceAt, printed, quadMatrix, sharedModifiers, type Depth, type Point } from '../keyboardart';

const PICTURES = import.meta.glob<string>('../keyboard/*.webp', { eager: true, import: 'default' });
const picture = (name: string) => PICTURES[`../keyboard/${name}.webp`];

/** The faces as they are drawn on: the letters' own sizes, set by eye on the render. */
const CAP = 100;
const BAR = 330;
const SCREEN = { w: 688, h: 110 };

const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches;

/** A text's size: `size`, or as much smaller as it takes to fit `room`. */
let ruler: CanvasRenderingContext2D | null = null;
function fit(text: string, size: number, weight: number, room: number): number {
  ruler ??= document.createElement('canvas').getContext('2d');
  if (!ruler) return size;
  ruler.font = `${weight} ${size}px ${getComputedStyle(document.body).fontFamily}`;
  return Math.min(size, Math.floor(((size * room) / ruler.measureText(text).width) * 10) / 10);
}

export interface DrawnKey {
  id: string;
  /** its shortcut, one string a key; empty when none works */
  keys: string[];
}

export interface Field {
  value: string;
  box: RefObject<HTMLTextAreaElement | null>;
  onChange: (v: string) => void;
  onPaste: () => void;
  onEnter: (e: { preventDefault: () => void }) => void;
}

interface Props {
  title: string;
  detail: string;
  /** smaller lines under it, while the page is on dictation; none: how to see what the other keys do */
  hints: string[];
  /** the page's last line, under everything */
  foot?: string | null;
  /** something is still missing: the page is about that alone */
  blocked: boolean;
  /** the small screen's two lines, while no key is shown and nothing listens */
  screen: { label: string; line: string };
  /** the keys whose features are on; the others stay blank */
  keys: DrawnKey[];
  /** the dictation key is down */
  down: boolean;
  /** the dictation key only moves */
  says: boolean;
  /** what the drawn dictation key does when it is clicked */
  onPress: (down: boolean) => void;
  /** set up: the other keys work in every app from here on */
  ready: boolean;
  /** the step where a cloud model can be added is still to come */
  later: boolean;
  canTranslate: boolean;
  field: Field | null;
  children?: ReactNode;
}

export function KeyboardStep({ title, detail, hints, foot, blocked, screen, keys, down, says, onPress, ready, later, canTranslate, field, children }: Props) {
  const dictation = keys.some((k) => k.id === 'dictation');
  const home = dictation ? 'dictation' : keys[0]?.id ?? '';
  const [shown, setShown] = useState(home);
  const [depth, setDepth] = useState<Record<string, Depth>>({});
  const [take, setTake] = useState<{ from: number; now: number } | null>(null);
  const [levels, setLevels] = useState<number[]>([]);
  const goal = useRef<Record<string, Depth>>({});
  const listening = take !== null && !says;
  const busy = useRef(false);
  /** the drawn dictation key is held with the mouse */
  const held = useRef(false);
  busy.current = listening;

  // ---- the keys
  const move = useCallback((id: string, to: boolean) => {
    const want: Depth = to ? 100 : 0;
    if ((goal.current[id] ?? 0) === want) return;
    goal.current[id] = want;
    setDepth((d) => ({ ...d, [id]: still() ? want : 40 }));
    // (to where it is going by then: a stroke shorter than this must not leave it down)
    if (!still()) setTimeout(() => setDepth((d) => ({ ...d, [id]: goal.current[id] ?? 0 })), 45);
  }, []);
  const tap = useCallback((id: string) => {
    if (busy.current) return;
    setShown(id);
    move(id, true);
    setTimeout(() => move(id, false), 320);
  }, [move]);

  useEffect(() => {
    move('dictation', down);
    if (!down) return;
    setShown('dictation');
    field?.box.current?.focus(); // (a click elsewhere took the keyboard from it: the words must still land there)
  }, [down]);
  // (a feature turned off elsewhere takes its key with it)
  useEffect(() => {
    if (!keys.some((k) => k.id === shown)) setShown(home);
  }, [keys.map((k) => k.id).join()]);

  useEffect(() => {
    const offs = [
      listen<{ action: string }>('onboarding://key', (p) => tap(p.action)),
      listen<{ on: boolean }>('onboarding://take', (p) => {
        setLevels([]);
        setTake(p.on ? { from: Date.now(), now: Date.now() } : null);
        if (p.on) setShown('dictation');
      }),
      listen<{ v: number }>('onboarding://level', (p) => setLevels((l) => [...l.slice(-5), Math.max(0, Math.min(1, p.v))])),
    ];
    return () => offs.forEach((o) => o());
  }, []);
  useEffect(() => {
    if (!take) return;
    const h = setInterval(() => setTake((v) => v && { ...v, now: Date.now() }), 250);
    return () => clearInterval(h);
  }, [take?.from]);

  // the field has the keyboard while it is there: what is said lands in it
  useEffect(() => {
    if (field) field.box.current?.focus();
  }, [!!field]);

  // ---- the picture: as large as the window has room for beside the words
  const [width, setWidth] = useState(496);
  useLayoutEffect(() => {
    const size = () => setWidth(Math.max(280, Math.min(496, innerWidth - 464, ((innerHeight - 96) * ART.size[0]) / ART.size[1])));
    size();
    window.addEventListener('resize', size);
    return () => window.removeEventListener('resize', size);
  }, []);
  const s = width / ART.size[0];
  const onFace = (w: number, h: number, face: Point[]): CSSProperties => {
    const m = quadMatrix(w, h, face.map(([x, y]) => [x * s, y * s]));
    return { width: w, height: h, transform: m ? `matrix3d(${m.join()})` : undefined };
  };

  const shared = sharedModifiers(keys.filter((k) => k.id !== 'dictation').map((k) => k.keys));
  const of = (id: string) => keys.find((k) => k.id === id);
  const main = shown === 'dictation' || !of(shown);
  const secs = take ? Math.floor((take.now - take.from) / 1000) : 0;
  const lines = listening ? { label: t('home.key.dictation'), line: `${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, '0')}` }
    : main ? screen : { label: of(shown)!.keys.join('+'), line: t(`home.key.${shown}`) };

  // (only for keys that do something: nothing is bound on a Linux without the shortcuts portal)
  const others = keys.some((k) => k.id !== 'dictation' && k.keys.length)
    ? shared ? t('welcome.keys.hint', { mods: shared.join('+') }) : t('welcome.keys.hint_other') : null;
  const back = t('welcome.keys.back', { key: '\u0000' }).split('\u0000');
  const note = keyNote(shown, of(shown)?.keys ?? [], { canTranslate, later, ready });

  return (
    <div className="ks">
      <div className="ks-words">
        <h1 id="wl-heading" className="ks-title">
          <span>{main ? title : t(`home.key.${shown}`)}</span>
          {!main && of(shown)!.keys.length > 0 && <Keys label={of(shown)!.keys.join('+')} tone={keyTone(shown) === 'coral' ? 'coral' : 'white'} size={18} />}
        </h1>
        <p className="ks-detail">{main ? detail : t(`welcome.keys.${shown}`)}</p>
        {/* the field stays where it is under what a key says, so it keeps the keyboard */}
        <div className="ks-mid" hidden={!field && !Children.toArray(children).length} data-away={main ? undefined : ''} aria-hidden={!main || undefined}>
          {field && (
            <div className="ks-field" onClick={() => field.box.current?.focus()} data-testid="welcome-try">
              <textarea ref={field.box} rows={1} value={field.value} placeholder={listening ? '' : t('welcome.keys.placeholder')} aria-label={t('welcome.keys.placeholder')}
                onChange={(e) => field.onChange(e.target.value)} onPaste={field.onPaste} onKeyDown={(e) => e.key === 'Enter' && field.onEnter(e)} />
              {listening && (
                <span className="ks-level" aria-hidden>
                  {Array.from({ length: 6 }, (_, i) => <i key={i} style={{ height: 5 + 17 * (levels[i - 6 + levels.length] ?? 0) }} />)}
                </span>
              )}
            </div>
          )}
          {children}
        </div>
        {main ? (hints.length ? hints : others && !blocked ? [others] : []).map((h, i) => <p key={i} className="ks-small" style={listening ? { visibility: 'hidden' } : undefined}>{h}</p>) : (
          <>
            {note && <p className="ks-small">{t(note)}</p>}
            {dictation ? (
              <button type="button" className="ks-back" onMouseDown={(e) => e.preventDefault()} onClick={() => setShown('dictation')}>
                {of('dictation')!.keys.length ? <>{back[0].trim()}<Keys label={of('dictation')!.keys.join('+')} tone="mint" size={13} />{back[1]?.trim()}</> : t('welcome.back')}
              </button>
            ) : others && <p className="ks-small">{others}</p>}
          </>
        )}
        {foot && <p className="ks-small">{foot}</p>}
      </div>
      <div className="ks-board" style={{ width, height: ART.size[1] * s }} data-testid="keyboard">
        <img src={picture('keyboard')} alt="" draggable={false} />
        {DRAWN.map(({ cap, id }) => {
          const art = ART.keys[cap];
          const d = depth[id] ?? 0;
          const face = faceAt(art, d);
          const key = of(id);
          const w = id === 'dictation' ? BAR : CAP;
          const [x, y, bw, bh] = art.box.map((v) => v * s);
          const [fx, fy] = [0, 1].map((i) => Math.min(...face.map((c) => c[i])) * s);
          const label = key ? (id === 'dictation' ? key.keys.join('+') : printed(key.keys, shared)) : '';
          const name = t(`home.key.${id}`);
          const act = id === 'dictation'
            ? { onPointerDown: () => press(true), onPointerUp: () => press(false), onPointerLeave: () => press(false) }
            : { onClick: () => tap(id) };
          const press = (on: boolean) => {
            if (!on && !held.current) return;
            held.current = on;
            if (on) setShown('dictation');
            if (says) move('dictation', on);
            else onPress(on);
          };
          return (
            <div key={id} style={{ display: 'contents' }}>
              {/* (all three stages stay loaded: the first press isn't a picture still coming) */}
              {([40, 100] as const).map((n) => <img key={n} src={picture(`key-${cap}-${n}`)} alt="" draggable={false} style={{ left: x, top: y, width: bw, height: bh, visibility: d === n ? 'visible' : 'hidden' }} />)}
              {key && (
                <>
                  <span className={`ks-print${id === 'dictation' ? ' long' : ''}`} data-tone={keyTone(id)} style={onFace(w, CAP, face)} aria-hidden>
                    {label && <b style={{ fontSize: id === 'dictation' ? fit(label, 34, 700, 130) : fit(label, label.length === 1 ? 34 : 30, 700, 72) }}>{label}</b>}
                    <span style={{ fontSize: id === 'dictation' ? fit(name, 30, 600, 118) : fit(name, 19, 600, 64) }}>{name}</span>
                  </span>
                  <button type="button" className="ks-key" onMouseDown={(e) => e.preventDefault()} {...act}
                    aria-label={[key.keys.join('+'), name].filter(Boolean).join(' ')} aria-description={id === 'dictation' ? undefined : t(`welcome.keys.${id}`)}
                    style={{ left: fx, top: fy, width: Math.max(...face.map((c) => c[0])) * s - fx, height: Math.max(...face.map((c) => c[1])) * s - fy,
                      clipPath: `polygon(${face.map(([px, py]) => `${px * s - fx}px ${py * s - fy}px`).join()})` }} />
                </>
              )}
            </div>
          );
        })}
        <span className="ks-screen" style={onFace(SCREEN.w, SCREEN.h, ART.screen)} aria-hidden>
          {lines.label && <b>{lines.label}</b>}
          <span>{lines.line}</span>
        </span>
      </div>
    </div>
  );
}
