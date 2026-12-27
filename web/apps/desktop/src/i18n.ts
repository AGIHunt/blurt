// The main window's strings (K10): this package's catalogs over @blurt/i18n's common words. The language comes
// from the app (`app_status.lang`, which follows config `lang` / the system); dates and numbers use its locale.
import { createI18n, resolveLang, type I18n, type Params } from '@blurt/i18n';
import EN from './locales/en.json';
import ZH from './locales/zh-Hans.json';
// Settings' words, from the Mac's own (Settings/Dictation/Capture/Speech/Models .strings) under "st.<the Mac's key>"
import SET_EN from './locales/settings.en.json';
import SET_ZH from './locales/settings.zh-Hans.json';

export const CATALOGS = { en: { ...EN, ...SET_EN }, 'zh-Hans': { ...ZH, ...SET_ZH } };

let current: I18n = createI18n(CATALOGS, resolveLang(null));

export function setLang(lang: string | null | undefined) {
  current = createI18n(CATALOGS, resolveLang(lang));
  if (typeof document !== 'undefined') document.documentElement.lang = current.lang;
  return current;
}

/** The desktop the app runs on (app_status): on Linux a string's `.linux` variant wins (the system keyring, not Windows'
 *  Credential Manager; Files, not File Explorer; the top bar, not the tray). */
let desk = 'win';
export function setDesk(p: string) {
  desk = p;
}
export const onLinux = () => desk === 'gnome';

export const i18n = () => current;
export const t = (key: string, p?: Params) => current.t(onLinux() && current.has(`${key}.linux`) ? `${key}.linux` : key, p);
export const plural = (key: string, n: number, p?: Params) => current.plural(onLinux() && current.has(`${key}.linux_other`) ? `${key}.linux` : key, n, p);
/** "3 minutes ago" from epoch seconds or ISO */
export const ago = (v: number | string | null | undefined) => (v == null || v === '' ? '' : current.formatRelative(v));

/** "Needs you: 3 new · 2 to verify" (K3 inbox); "" when nothing needs you. */
export function needsYou(fresh: number, verify: number): string {
  const parts = [fresh ? plural('inbox.part.new', fresh) : '', verify ? plural('inbox.part.verify', verify) : ''].filter(Boolean);
  return parts.length ? t('inbox.needs_you', { parts: parts.join(' · ') }) : '';
}

/** A command error in the UI language: the CLI's machine code at its end (`… [needs_project]`) → `error.<code>`. */
export function errText(e: unknown): string {
  const code = String(e).match(/\[([a-z_]+)\]\s*$/)?.[1] ?? 'unknown';
  return current.has(`error.${code}`) ? current.t(`error.${code}`) : current.t('error.unknown');
}
