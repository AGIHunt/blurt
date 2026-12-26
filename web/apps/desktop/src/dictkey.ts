// The dictation key and the key that cancels (record.dictation.key / cancel_key): what is stored, and their names. The
// engine reads the same values (src-tauri dictation/prefs.rs, trigger.rs): a modifier by its name, or a combination or an
// F-key as record.hotkeys writes them ("ctrl+Space", "F5").
import { api, builds, type AppStatus } from './api';
import { S } from './settings/kit';
import { comboLabel } from './util';

type Dict = { key?: unknown; cancel_key?: unknown };

export const KEYS = ['right_option', 'either_option', 'right_control'] as const;
export const CANCELS = { esc: 'Esc', ctrl_esc: 'Ctrl+Esc', shift_esc: 'Shift+Esc' } as const;

const isCombo = (v: unknown): v is string => typeof v === 'string' && (/^F\d{1,2}$/.test(v) || /^((ctrl|opt|shift|cmd)\+)+[^+]+$/.test(v));

/** The stored key: one of KEYS, or a combination's spec; anything else is right Alt. */
export const dictationKey = (d: Dict): string => (KEYS.includes(d.key as never) || isCombo(d.key) ? (d.key as string) : 'right_option');
export const cancelKey = (d: Dict): string => ((d.cancel_key as string) in CANCELS || isCombo(d.cancel_key) ? (d.cancel_key as string) : 'esc');

/** "Right Alt", "Right Ctrl", "Ctrl+Space" */
export const keyName = (key: string) => (isCombo(key) ? comboLabel(key) : S(`dictation.key.${key}`));
export const dictationKeyName = (d: Dict) => keyName(dictationKey(d));
export const cancelKeyName = (d: Dict) => CANCELS[cancelKey(d) as keyof typeof CANCELS] ?? comboLabel(cancelKey(d));

/** The key that dictates here: the settings' own, or on Linux without /dev/input the shortcut GNOME bound, whatever the
 *  settings say. "" while GNOME has none: no sentence names a key then. (GNOME binds after the launch: read app_status again
 *  on hotkeys://changed.) */
export const boundKeyName = (status: AppStatus, cfg: Record<string, any> | null | undefined): string =>
  builds(status).portalKey ?? dictationKeyName(cfg?.record?.dictation ?? {});

/** The key inside a sentence: "the right Alt key", "Ctrl+Space" */
export const dictationKeyInline = (d: Dict) => {
  const k = dictationKey(d);
  return isCombo(k) ? S('dictation.key.custom.inline', comboLabel(k)) : S(`dictation.key.${k}.inline`);
};

/** Right Ctrl while this window has the focus: the key hook doesn't hear Blurt's own windows, so it is passed on, as
 *  App.tsx does with Alt — and what is pressed or clicked with it, which makes it a shortcut (Ctrl+C) and not the
 *  dictation key. (The engine drops it when another key is chosen.) */
export function passRightCtrl() {
  let down = false;
  const tell = (code: string, d: boolean) => void api.dictationKey(code, d).catch(() => {});
  const key = (e: KeyboardEvent) => {
    const is = e.type === 'keydown';
    if (e.code === 'ControlRight') {
      // a shortcut field is recording keys; the Welcome's check only looks at the press
      if (e.repeat || (is && document.querySelector('.st-key.rec, [data-key-probe]'))) return;
      if (is || down) tell(e.code, is);
      down = is;
    } else if (is && down) tell('Joined', true);
  };
  window.addEventListener('keydown', key, true);
  window.addEventListener('keyup', key, true);
  window.addEventListener('mousedown', () => down && tell('Joined', true), true);
  // let go of somewhere else: its release comes from the hook
  window.addEventListener('blur', () => (down = false));
}
