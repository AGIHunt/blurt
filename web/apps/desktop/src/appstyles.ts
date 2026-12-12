// The style of each app (the Mac's BlurtCore DictationStyleApps and DictationStyleChoice): which apps Settings →
// Dictation → Style by app lists, and what a choice stores there and in a dictation's detail. The engine reads the same
// keys (src-tauri dictation/prefs.rs `Styles`). Tested with the Mac's cases: tests/fixtures/dictation_style_apps.json.

export type StyleId = 'verbatim' | 'light' | 'structured' | 'auto';
export const STYLES: StyleId[] = ['verbatim', 'light', 'structured', 'auto'];
export const CATEGORIES = ['chat', 'code', 'mail', 'notes', 'other'] as const;

/** record.dictation.styles as stored: "default", a category's, {apps: {app: style}}, the learned ones. */
export type Styles = Record<string, any>;
/** …with record.dictation.polish ("off": Verbatim everywhere; undefined: on). */
export type Stored = { styles: Styles; polish: 'off' | undefined };

/** An app as `dictation_apps` gives it: its executable's stem, and what kind of app it is. */
export interface UsedApp {
  app: string;
  name: string | null;
  exe_path: string | null;
  takes: number;
  category: (typeof CATEGORIES)[number];
  terminal: boolean;
}

const style = (v: unknown): StyleId | undefined => (STYLES.includes(v as StyleId) ? (v as StyleId) : undefined);
const polishes = (v: unknown) => !!style(v) && v !== 'verbatim';

/** "Code.exe", "C:\…\Code.exe" → "code" (dictation/apps.rs `stem`) */
export const stem = (exe: string) => (exe.split(/[\\/]/).pop() ?? exe).toLowerCase().replace(/\.exe$/, '');

/** The apps with a style of their own. */
export const ownStyles = (s: Styles): Record<string, StyleId> =>
  Object.fromEntries(Object.entries((s.apps ?? {}) as Record<string, unknown>).flatMap(([k, v]) => (style(v) ? [[stem(k), style(v)!]] : [])));

/** Auto in every app (a terminal has no layout: Light there, unless it is set to another). */
export const defaultStyle = (s: Styles): StyleId => style(s.default) ?? 'auto';

/** An app or a kind of app has a style of its own that polishes. */
const polishesSomewhere = (s: Styles) => CATEGORIES.some((c) => polishes(s[c])) || Object.values(ownStyles(s)).some(polishes);

/** Only what says something is stored. */
function tidy(s: Styles): Styles {
  const out: Styles = { ...s };
  for (const k of ['default', ...CATEGORIES]) if (!style(out[k])) delete out[k];
  if (!out.learned?.length) delete out.learned;
  if (!Object.keys(out.apps ?? {}).length) delete out.apps;
  return out;
}

/** The one Style choice: Verbatim turns polish off, unless an app or a kind of app has a style that polishes. */
export function choose(v: StyleId, s: Styles): Stored {
  const styles = tidy({ ...s, default: v === 'auto' ? undefined : v });
  return { styles, polish: v === 'verbatim' && !polishesSomewhere(styles) ? 'off' : undefined };
}

/** The styles in effect: with polish off every app is Verbatim, whatever is still stored for it. */
export function effective({ styles, polish }: Stored): Styles {
  if (polish !== 'off') return styles;
  const out: Styles = { ...styles, default: 'verbatim', apps: Object.fromEntries(Object.entries(ownStyles(styles)).filter(([, v]) => !polishes(v))) };
  for (const c of CATEGORIES) if (polishes(out[c])) delete out[c];
  return tidy(out);
}

/** An app's own style (null: back to the one it would have without). A style that polishes turns polish on for that app
 *  alone: the default stays Verbatim, and styles stored but not in effect don't come back with it. A style set here is
 *  the user's, not learned. */
export function setApp(v: StyleId | null, app: string, was: Stored): Stored {
  const off = was.polish === 'off';
  const turnsOn = off && polishes(v);
  const s = turnsOn ? effective(was) : was.styles;
  const apps = ownStyles(s);
  if (v) apps[app] = v;
  else delete apps[app];
  const styles = tidy({ ...s, apps, learned: ((s.learned ?? []) as string[]).filter((a) => stem(a) !== app) });
  const stays = off ? !turnsOn : defaultStyle(styles) === 'verbatim' && !polishesSomewhere(styles);
  return { styles, polish: stays ? 'off' : undefined };
}

/** The style an app has without one of its own: its kind's, else the default. */
export function inherited(a: Pick<UsedApp, 'category' | 'terminal'>, s: Styles): StyleId {
  const d = style(s[a.category]) ?? defaultStyle(s);
  return d === 'auto' && a.terminal && !style(s[a.category]) ? 'light' : d;
}

/** How many of the most used apps show without asking for more. */
export const TOP = 5;

/** The list: the most used apps and every app with a style of its own, the used ones in their order, then the others
 *  (`added`, the ones picked on this visit, last). An app changed on this visit (`kept`) stays where it is, so a row never
 *  leaves from under the pointer. One app alone is never put behind "More apps". */
export function rows(used: string[], s: Styles, kept: string[] = [], added: string[] = []): { shown: string[]; more: string[] } {
  const mine = new Set([...Object.keys(ownStyles(s)), ...kept, ...added]);
  let shown = used.filter((a, i) => i < TOP || mine.has(a));
  let more = used.filter((a) => !shown.includes(a));
  if (more.length === 1) [shown, more] = [used, []];
  const never = [...mine].filter((a) => !used.includes(a));
  return { shown: [...shown, ...never.filter((a) => !added.includes(a)).sort(), ...added.filter((a) => never.includes(a))], more };
}
