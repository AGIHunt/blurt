// Settings → Dictation: the rows of dictation's key and of the key that cancels (the Mac's KeyPopup, HotkeySettings.swift).
// A pop-up with the usual keys and Custom…, which puts a recorder in its place: an F-key or a combination, by the rules
// of Settings → Shortcuts (hotkeys.rs `set`) — what every app or Windows uses is refused with the reason, and keys
// another action has can be swapped. A clash written into the config by hand is said under the row.
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { api, type HotkeyResult, type HotkeyRow } from '../api';
import { CANCELS, cancelKey, dictationKey, KEYS, keyName } from '../dictkey';
import { onLinux, shortcutTitle } from '../settings/catalog';
import { keyTone } from '@blurt/ui';
import { Keys } from '@blurt/ui/react';
import { t } from '../i18n';
import { Popup, Row, S } from '../settings/kit';
import { comboFromEvent, comboLabel } from '../util';

type Slot = 'dictation_key' | 'dictation_cancel';
const CUSTOM = 'custom…';
const platform = () => (onLinux() ? 'gnome' : 'win');
const label = (combo: string) => comboLabel(combo, platform());

/** Why a combination isn't taken, or isn't working. */
function why(r: HotkeyResult | HotkeyRow, combo: string): string {
  switch (r.result) {
    case 'common':
      return S('capture.keys.reserved_pick', combo, S(`capture.keys.std.${r.name}`));
    case 'system': {
      const k = `win.keys.app.${(r.name ?? '').toLowerCase().replace(/[^a-z]+/g, '_').replace(/^_|_$/g, '')}`;
      const name = S(k);
      return S('win.keys.system_named', combo, name === k ? r.name ?? '' : name);
    }
    case 'duplicate':
      return S('capture.keys.duplicate', S(shortcutTitle(('action' in r && 'of' in r ? r.of : r.action) ?? '')));
    case 'taken':
      return S('capture.keys.failed');
    case 'invalid':
      return S('win.keys.invalid', onLinux() ? 'Super' : 'Win');
    default:
      return '';
  }
}

/** The recorder in the pop-up's place (the look of Settings → Shortcuts' field); Esc or a click elsewhere leaves it. */
function Recorder({ name, onDone }: { name: string; onDone: (combo: string | null) => void }) {
  const [held, setHeld] = useState('');
  const ref = useRef<HTMLButtonElement>(null);
  // while it records Blurt's own global hotkeys stand down, so the keys of another action reach it
  useEffect(() => {
    ref.current?.focus();
    void api.suspendShortcuts(true).catch(() => {});
    return () => void api.suspendShortcuts(false).catch(() => {});
  }, []);
  const mods = (e: React.KeyboardEvent) => [e.ctrlKey && 'Ctrl', e.altKey && 'Alt', e.shiftKey && 'Shift', e.metaKey && (onLinux() ? 'Super' : 'Win')].filter(Boolean) as string[];
  return (
    <button ref={ref} type="button" className="st-key rec" aria-label={name} data-testid="key-recorder" onBlur={() => onDone(null)}
      onKeyUp={(e) => setHeld(mods(e).join('+'))}
      onKeyDown={(e) => {
        e.preventDefault();
        e.stopPropagation();
        if (e.key === 'Escape') return onDone(null);
        const c = comboFromEvent(e);
        if (c) onDone(c);
        else setHeld(mods(e).join('+'));
      }}>
      {held ? <Caps label={held} /> : <span className="st-key-type">{S('capture.keys.type')}</span>}
      <Keys label="Esc" />
    </button>
  );
}

const Caps = ({ label: l }: { label: string }) => <Keys label={l} size={12} />;

function KeyRow({ id, slot, value, choices, combos, detail, onPick, reload }: {
  id: string;
  slot: Slot;
  /** what is stored: a choice, or a combination's spec */
  value: string;
  choices: [string, string][];
  /** a combination can be recorded here */
  combos: boolean;
  detail?: ReactNode;
  onPick: (v: string) => void;
  /** the config changed under this page (hotkeys.rs wrote it) */
  reload: () => Promise<unknown>;
}) {
  const [recording, setRecording] = useState(false);
  const [ask, setAsk] = useState<{ r: HotkeyResult; combo: string } | null>(null);
  const [clash, setClash] = useState<HotkeyRow | null>(null);
  const own = choices.some(([k]) => k === value) ? null : value;
  useEffect(() => {
    let live = true;
    const read = () => void api.dictationKeyRows().then((r) => live && setClash(r[slot === 'dictation_key' ? 'key' : 'cancel']), () => {});
    read();
    return () => void (live = false);
  }, [slot, value]);

  const record = async (combo: string | null) => {
    setRecording(false);
    if (!combo || combo === value) return setAsk(null);
    const r = await api.setShortcut(slot, combo);
    setAsk(r.result === 'ok' ? null : { r, combo });
    await reload();
  };
  // the keys another action has: it gets this one's, or none (dictation's other key: its default)
  const swap = async () => {
    if (!ask?.r.action) return;
    await api.setShortcut(slot, 'off');
    await api.setShortcut(ask.r.action, own ?? 'off');
    await api.setShortcut(slot, ask.combo);
    setAsk(null);
    await reload();
  };

  const name = S(slot === 'dictation_key' ? 'dictation.settings.key' : 'dictation.settings.cancel_key');
  const other = ask?.r.result === 'duplicate' ? ask.r.action : undefined;
  let line: ReactNode = detail;
  let warn = false;
  if (other) {
    const back = { dictation_key: keyName('right_option'), dictation_cancel: CANCELS.esc }[other as Slot];
    const to = own ? label(own) : back;
    line = (
      <span className="st-ask">
        <span>{to ? S('capture.keys.swap.ask_outcome', S(shortcutTitle(other)), to) : S('capture.keys.move.ask_outcome', S(shortcutTitle(other)), label(ask!.combo))}</span>
        <button type="button" className="st-ask-ok" onClick={swap}>{S(to ? 'capture.keys.swap.ok' : 'capture.keys.move.ok')}</button>
        <button type="button" className="st-ask-no" onClick={() => setAsk(null)}>{S('capture.keys.swap.cancel')}</button>
      </span>
    );
  } else if (ask) [line, warn] = [why(ask.r, label(ask.combo)), true];
  else if (own && clash && clash.result !== 'ok') [line, warn] = [why(clash, label(own)), true];

  return (
    <Row id={id} detail={line} warn={warn}>
      {recording ? (
        <Recorder name={name} onDone={record} />
      ) : (
        <Popup label={name} value={value} dividers={combos ? [choices.length + (own ? 1 : 0)] : []}
          choices={[...choices, ...(own ? [[own, label(own)] as [string, string]] : []), ...(combos ? [[CUSTOM, S('dictation.settings.key.custom')] as [string, string]] : [])]}
          onChange={(v) => {
            setAsk(null);
            if (v === CUSTOM) setRecording(true);
            else onPick(v);
          }} />
      )}
    </Row>
  );
}

/** GNOME holds the key that starts dictation (no keyboard can be read): click it and press others, and GNOME asks before it
 *  changes. `value`: the keys it has ("Menu"), "" while the shortcut isn't added. */
export function PortalKeyRow({ value }: { value: string }) {
  const [recording, setRecording] = useState(false);
  const [sent, setSent] = useState<string | null>(null);
  const [ask, setAsk] = useState<{ r: HotkeyResult; combo: string } | null>(null);
  const name = S('dictation.settings.key');
  const record = async (combo: string | null) => {
    setRecording(false);
    setAsk(null);
    if (!combo || label(combo) === value) return;
    setSent(label(combo));
    const r = await api.setShortcut('dictation_key', combo).finally(() => setSent(null));
    if (r.result !== 'ok' && r.result !== 'declined') setAsk({ r, combo });
  };
  const other = ask?.r.result === 'duplicate' ? ask.r.action : undefined;
  const line = other ? (
    <span className="st-ask">
      <span>{S('capture.keys.swap.ask_outcome', S(shortcutTitle(other)), value)}</span>
      <button type="button" className="st-ask-ok" onClick={() => {
        void api.swapShortcut('dictation_key', ask!.combo, other).catch(() => {});
        setAsk(null);
      }}>{S('capture.keys.swap.ok')}</button>
      <button type="button" className="st-ask-no" onClick={() => setAsk(null)}>{S('capture.keys.swap.cancel')}</button>
    </span>
  ) : ask ? why(ask.r, label(ask.combo)) : S('dictation.key.portal.detail');
  return (
    <Row id="dictation.key" detail={line} warn={!!ask && !other}>
      {recording ? (
        <Recorder name={name} onDone={record} />
      ) : value ? (
        <button type="button" className={`st-key${sent ? ' pending' : ''}`} aria-label={`${name}: ${sent ?? value}`} data-testid="dictation-portal-key" onClick={() => setRecording(true)}>
          <Keys label={sent ?? value} size={12} tone={keyTone('dictation_key')} />
        </button>
      ) : (
        <button type="button" onClick={() => void api.askShortcuts().catch(() => {})}>{t('home.keys.add')}</button>
      )}
    </Row>
  );
}

/** …and Esc, which GNOME asks about by itself: it is Blurt's only while it cancels something. */
export function PortalCancelRow({ esc, bound }: { esc: string | null; bound: boolean }) {
  return (
    <Row id="dictation.cancel_key" detail="">
      {esc ? <span className="st-key static"><Keys label={esc} size={12} /></span> : <button type="button" onClick={() => void api.askShortcuts(bound ? 'esc' : undefined).catch(() => {})}>{t('home.keys.add')}</button>}
    </Row>
  );
}

/** The key that starts dictation. Linux has no Custom…: what reads the keyboard there can't keep a key from the app. */
export function DictationKeyRow({ d, onPick, reload }: { d: Record<string, any>; onPick: (key: string) => void; reload: () => Promise<unknown> }) {
  const key = dictationKey(d);
  return (
    <KeyRow id="dictation.key" slot="dictation_key" value={key} combos={!onLinux()} choices={KEYS.map((k) => [k, keyName(k)])}
      detail={key === 'either_option' ? S('dictation.settings.either_hint') : undefined} onPick={onPick} reload={reload} />
  );
}

/** The key that cancels: Esc, with a modifier, or the user's own. */
export function CancelKeyRow({ d, onPick, reload }: { d: Record<string, any>; onPick: (key: string | undefined) => void; reload: () => Promise<unknown> }) {
  const choices = Object.entries(CANCELS).map(([k, l]) => [k, k === 'esc' ? S('dictation.settings.cancel_key.default', l) : l] as [string, string]);
  return <KeyRow id="dictation.cancel_key" slot="dictation_cancel" value={cancelKey(d)} combos choices={choices} onPick={(v) => onPick(v === 'esc' ? undefined : v)} reload={reload} />;
}
