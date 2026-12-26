// Settings (the Mac's SettingsPage): a page of the main window, beside its sidebar (2026-12-11,
// docs/design/windows-parity/settings.md §2). A navigation column — the search field on top, then what is global: General
// (with the five features' switches), Models & API, Shortcuts, Recording & Projects, Agents, Privacy, Storage — and the
// pane, or the search results while there is a query. A feature's own options are on its page (FeatureOptions.tsx); the
// search finds them too, says which page has them and goes there. A link into an off capability lands on its switch in
// General. Ctrl+F focuses the search (the Mac's ⌘F), Esc clears it, ↓ / ↑ walk the results, Enter opens one; in the
// column ↑ ↓ Home End go between the panes; Esc leaves Settings. The last pane is remembered (app.settings_pane).
// What each pane has and what it leaves out on Windows: docs/design/windows-parity/settings.md.
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { unboundText } from '../home';
import { Icon } from '@blurt/icons';
import { api, builds, listen, type AppStatus, type HotkeyResult, type HotkeyRow, type LoginItem, type MicState, type ProjectList, type Settings } from '../api';
import { keyTone } from '@blurt/ui';
import { Keys } from '@blurt/ui/react';
import { i18n, t } from '../i18n';
import { boundKeyName, dictationKeyName as dictKeyOf } from '../dictkey';
import { comboFromEvent, comboLabel, keyInText } from '../util';
import {
  ACTIONS, ENTRIES, pane, paneOf, paneReason, placeOf, reason, results, SECTIONS, setArguments, SETTINGS_PANES, SHORTCUT_SECTIONS, shortcutTitle,
  SUGGESTIONS, TABS, target, textIn, type Entry, type Key, type PaneId, type ResultGroup, onLinux,
} from '../settings/catalog';
import { CAPS, owner, paneShown, rowShown, type Capability, type Off } from '../capabilities';
import { openSettings } from '../settings/open';
import { setCapability, useOff } from './useCapabilities';
import { Group, Line, Page, Popup, requestFlash, Row, S, Switch, TextLink, Toggle, lang, setPlatform } from '../settings/kit';
import { Menu, type MenuAt, type MenuEntry } from './Menu';
import { ProjectGlyph } from './glyphs';
import { OkMark } from './Welcome';
import '../settings/settings.css';
import { AgentsPane } from './AgentsSettings';
import { ModelsPane } from './DictationSettings';
import { StoragePane } from './StorageSettings';
import { revealLabel } from '../reveal';

const REPO = 'https://github.com/AGIHunt/blurt';
const guideURL = () => `${REPO}/blob/main/docs/guide.md#${lang() === 'zh-Hans' ? encodeURIComponent('中文') : 'english'}`;

type Save = (patch: Record<string, unknown>) => Promise<void>;

/** What the Settings page and a feature's Options tab both read: the settings, the app's state, how a patch is saved,
 *  a shortcut's keys, and which rows this build and the capabilities that are on show. */
export function useSettings(given: AppStatus, onToast: (m: string) => void) {
  // read again when the page opens and whenever the shortcuts change: GNOME binds the dictation key (the portal's
  // dialog) after the app started, and app_status says which key it bound
  const [status, setStatus] = useState(given);
  useEffect(() => setStatus(given), [given]);
  const { off } = useOff();
  setPlatform(status.platform);        // the strings' .linux variants (kit S)
  const [s, setS] = useState<Settings | null>(null);
  const reload = useCallback(() => api.settings().then(setS, (e) => onToast(String(e))), [onToast]);
  useEffect(() => {
    reload();
    api.status().then(setStatus, () => {});
    return listen<HotkeyRow[]>('hotkeys://changed', (rows) => {
      setS((x) => (x ? { ...x, hotkeys: rows } : x));
      api.status().then(setStatus, () => {});
    });
  }, []);
  const save: Save = async (patch) => {
    await api.setSettings(patch);
    await reload();
  };

  // titles that name a hotkey ("Alt+Shift+T translates into"): the user's key, else the action's name; the dictation
  // key's name for Dictation's line in General ("Press Right Alt and speak…")
  const keyOf = useCallback((a: string) => s?.hotkeys.find((r) => r.action === a && r.spec !== 'off')?.label ?? '', [s]);
  const dictKeyName = boundKeyName(status, s?.config);
  setArguments((k): Record<string, string> | Key | undefined => {
    if (k === 'settings.screen_text.translate' || k === 'settings.screen_text.section.translate') return { '1': keyOf('translate') || S('capture.action.translate') };
    // Copy Text from Screen's Copy section names its own key, as Translate does (the Mac's "Copy (⌥C)")
    if (k === 'settings.screen_text.section.copy') return { '1': keyOf('text') || S('capture.action.text') };
    // (GNOME has no key for it: only what it does)
    if (k === 'feature.dictation.what') return dictKeyName ? { a: keyInText(dictKeyName, lang()) } : 'speech.purpose.dictation.detail';
    return undefined;
  });

  /** what this build shows (app_status `features`): dictation on Windows and Linux, Copy Text from Screen and the
   *  Windows screenshot cards on Windows; with GNOME's portal key, no Esc / Shift / Ctrl taps inside a take */
  const win = status.platform === 'win';
  const { dictation, screenText, portalKey } = builds(status);
  const portal = portalKey !== null;
  const shown = useCallback(
    (e: Entry) => {
      const p = paneOf(e.id);
      if (!dictation && (p === 'dictation' || e.id === 'shortcuts.dictation_key' || e.id === 'speech.dictation' || e.id === 'speech.polish' || e.id === 'speech.translate')) return false;
      if (!screenText && (p === 'screentext' || e.id === 'shortcuts.text' || e.id === 'shortcuts.translate' || e.id === 'speech.vision')) return false;
      // the screenshot cards' and the card drag's settings are Windows' (island_drop_win, card_drag_win)
      if (!win && (e.section === 'cards.snaps' || e.section === 'cards.drag')) return false;
      if (portal && (e.id === 'dictation.cancel_key' || e.id === 'dictation.modifier_tap')) return false;
      if (status.platform !== 'gnome' && e.id === 'screentext.allow') return false;
      // a capability that isn't built here has no switch either
      if ((!dictation && e.id === 'general.feature.dictation') || (!screenText && e.id === 'general.feature.screen_text')) return false;
      // a capability that is off: its pane, its rows elsewhere (its shortcuts) and its results go with it
      return rowShown(e.id, off) && (e.kind !== 'section' || rowShown(e.section ?? e.id, off));
    },
    [win, dictation, screenText, portal, status.platform, off],
  );
  return { s, reload, save, status, off, keyOf, win, portalKey, shown };
}

/** What the window asks Settings to show (App.tsx `openSettings`): a pane (none: the one last shown), a row to point at,
 *  a look for updates. `n` counts the asks, so the same one works twice. */
export interface SettingsAsk { pane: PaneId | null; row: string | null; checkUpdates?: boolean; n: number }

export function SettingsView({ status: given, ask, onToast, onLang, onWelcome, onLeave, back }: {
  status: AppStatus;
  ask: SettingsAsk;
  onToast: (m: string) => void;
  onLang: (lang: string) => void;
  onWelcome?: () => void;
  /** back to what the window showed before */
  onLeave: () => void;
  /** the main sidebar is folded away: Back stands over the column */
  back: boolean;
}) {
  const { s, reload, save, status, off, shown } = useSettings(given, onToast);
  const [cur, setCur] = useState<PaneId | null>(ask.pane);
  const [query, setQuery] = useState('');
  const [checkUpdates, setCheckUpdates] = useState(0);
  const search = useRef<HTMLInputElement>(null);
  const nav = useRef<HTMLDivElement>(null);

  const go = useCallback((p: PaneId, row?: string | null) => {
    setQuery('');
    setCur(p);
    api.setSettings({ app: { settings_pane: p } }).catch(() => {});
    if (row) requestFlash(row);
  }, []);
  // asked for a pane (the tray, a link, a button elsewhere in the window), or for where it was left
  useEffect(() => {
    setQuery('');
    if (ask.pane) setCur(ask.pane);
    if (ask.row) requestFlash(ask.row);
    // ⌘, on the Mac: the cursor in the search field, ready to type
    else setTimeout(() => search.current?.focus(), 0);
    if (ask.checkUpdates) setCheckUpdates((n) => n + 1);
  }, [ask.n]);
  useEffect(() => {
    if (!s || cur) return;
    const last = target(s.config?.app?.settings_pane, off);
    setCur((last.page === 'settings' && last.pane) || 'general');
  }, [s, cur, off]);
  // the pane on show belongs to a capability just turned off (a hand edit): General, at that capability's switch — one
  // click from having it back
  useEffect(() => {
    if (cur && !paneShown(cur, off)) openSettings(cur);
  }, [off, cur]);

  // Ctrl+F: the search field (the Mac's ⌘F)
  useEffect(() => {
    const k = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && !e.altKey && e.key.toLowerCase() === 'f') {
        e.preventDefault();
        search.current?.focus();
        search.current?.select();
      }
    };
    window.addEventListener('keydown', k);
    return () => window.removeEventListener('keydown', k);
  }, []);

  const panes = SETTINGS_PANES.filter((p) => paneShown(p.id, off));
  const groups = useMemo(() => (query.trim() ? results(query, lang(), shown) : []), [query, shown]);
  const counts = useMemo(() => new Map(groups.map((g) => [g.pane, g.paneHit ? ENTRIES.filter((e) => paneOf(e.id) === g.pane && shown(e) && !ACTIONS.has(e.id)).length : g.hits.length])), [groups, shown]);
  const searching = !!query.trim();

  // the results' stops for ↑ / ↓ / Enter
  const stops = useMemo(() => groups.flatMap((g) => [...(g.paneHit ? [{ pane: g.pane, row: null as string | null }] : []), ...g.hits.slice(0, g.paneHit ? 6 : 99).map((h) => ({ pane: g.pane, row: h.entry.id as string | null }))]), [groups]);
  const [sel, setSel] = useState(0);
  useEffect(() => setSel(0), [query]);
  const open = (i: number) => {
    const st = stops[i];
    if (!st) return;
    // a feature's option: its page, at its tab
    if (pane(st.pane)?.page) openSettings(st.row ? `${st.pane}/${st.row}` : st.pane);
    else go(st.pane, st.row);
  };

  // ↑ ↓ Home End in the column: the pane with them, as in a list
  const step = (e: React.KeyboardEvent) => {
    const i = panes.findIndex((p) => p.id === (e.target as HTMLElement).dataset.pane);
    const to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: panes.length - 1 }[e.key];
    if (to === undefined || i < 0) return;
    e.preventDefault();
    const p = panes[Math.max(0, Math.min(panes.length - 1, to))];
    nav.current?.querySelector<HTMLElement>(`[data-pane="${p.id}"]`)?.focus();
    go(p.id);
  };

  const cfg = s?.config ?? {};
  return (
    <div className="st" data-testid="settings">
      <nav className="st-side" aria-label={t('mw.settings')}>
        <div className="st-side-head">
          {back && (
            <button type="button" className="st-back" onClick={onLeave} aria-label={t('settings.back')} title={`${t('settings.back')} (Esc)`} data-testid="settings-back">
              <Icon name="chevron-left" size={16} />
            </button>
          )}
          <h1 className="st-title">{t('mw.settings')}</h1>
        </div>
        <div className="st-search">
          <Icon name="search" size={14} />
          <input
            ref={search}
            type="search"
            data-testid="settings-search"
            placeholder={S('settings.search.placeholder')}
            aria-label={S('settings.search.placeholder')}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Escape') {
                e.preventDefault();
                if (query) setQuery('');
                else onLeave();
              } else if (e.key === 'ArrowDown' && searching) {
                e.preventDefault();
                setSel((x) => Math.min(stops.length - 1, x + 1));
              } else if (e.key === 'ArrowUp' && searching) {
                e.preventDefault();
                setSel((x) => Math.max(0, x - 1));
              } else if (e.key === 'ArrowDown') {
                e.preventDefault();
                nav.current?.querySelector<HTMLElement>('[tabindex="0"]')?.focus();
              } else if (e.key === 'Enter' && searching) {
                e.preventDefault();
                open(sel);
              }
            }}
          />
        </div>
        <div className="st-panes" ref={nav} onKeyDown={step}>
          {panes.map((p, i) => {
            const n = searching ? counts.get(p.id) ?? 0 : null;
            const on = !searching && cur === p.id;
            // one stop for Tab: the pane on show
            const stop = cur && panes.some((x) => x.id === cur) ? cur === p.id : i === 0;
            return (
              <button key={p.id} type="button" className={`st-pane ${on ? 'sel' : ''} ${n === 0 && groups.length ? 'dim' : ''}`} aria-current={on ? 'page' : undefined}
                tabIndex={stop ? 0 : -1} data-pane={p.id} data-testid={`settings-tab-${p.id}`} onClick={() => go(p.id)}>
                <Icon name={p.icon} size={16} />
                <span>{S(p.title)}</span>
                {n ? <span className="st-count">{i18n().formatNumber(n)}</span> : null}
              </button>
            );
          })}
        </div>
      </nav>
      {!s || !cur ? (
        <div className="st-page" aria-busy="true" />
      ) : searching ? (
        <SearchResults query={query} groups={groups} stops={stops} sel={sel} setSel={setSel} open={open} clear={() => setQuery('')} setQuery={setQuery} hotkeys={s.hotkeys}
          counts={counts} dictKey={boundKeyName(status, cfg)} />
      ) : cur === 'general' ? (
        <GeneralPane status={status} cfg={cfg} save={save} onToast={onToast} onLang={onLang} onWelcome={onWelcome} checkUpdates={checkUpdates} off={off} shown={shown} />
      ) : cur === 'recording' ? (
        <RecordingPane cfg={cfg} save={save} onToast={onToast} intoShown={rowShown('projects.capture_into', off)} />
      ) : cur === 'speech' ? (
        <ModelsPane status={status} onToast={onToast} />
      ) : cur === 'shortcuts' ? (
        <ShortcutsPane s={s} status={status} reload={reload} goDictation={() => openSettings('dictation/dictation.key')} off={off} />
      ) : cur === 'agents' ? (
        <AgentsPane cfg={cfg} save={save} onToast={onToast} />
      ) : cur === 'privacy' ? (
        <PrivacyPane go={go} />
      ) : (
        <StoragePane status={status} s={s} save={save} onToast={onToast} />
      )}
    </div>
  );
}

/** The tab of its feature's page a row is on, by name ("选项", "历史"); null: on the Settings page. */
const tabOf = (id: string): string | null => {
  const at = placeOf(paneOf(id), id);
  return at.page === 'settings' ? null : t(TABS[at.page].find((x) => x.id === at.tab)!.title);
};
/** A group's name in the results: a feature's says which page and tab ("听写 → 选项"), the one its first hit is on. */
const whereOf = (g: ResultGroup) => {
  const p = pane(g.pane)!;
  if (!p.page) return { name: S(p.title), tab: null };
  const tab = (!g.paneHit && tabOf(g.hits[0].entry.id)) || t('page.tab.options');
  return { name: t('settings.where', { a: S(p.title), b: tab }), tab };
};

// ------------------------------------------------------------------ search results

/** The matched words in bold (the Mac's results), the rest as it is. */
function Marked({ text, q }: { text: string; q: string }) {
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return <>{text}</>;
  const lo = text.toLowerCase();
  const at = words.map((w) => [lo.indexOf(w), w.length] as const).filter(([i]) => i >= 0).sort((a, b) => a[0] - b[0])[0];
  if (!at) return <>{text}</>;
  return <>{text.slice(0, at[0])}<b>{text.slice(at[0], at[0] + at[1])}</b>{text.slice(at[0] + at[1])}</>;
}

function SearchResults({ query, groups, stops, sel, setSel, open, clear, setQuery, hotkeys, counts, dictKey }: {
  query: string;
  groups: ResultGroup[];
  stops: { pane: PaneId; row: string | null }[];
  sel: number;
  setSel: (i: number) => void;
  open: (i: number) => void;
  clear: () => void;
  setQuery: (q: string) => void;
  hotkeys: HotkeyRow[];
  /** each pane's hits, as the sidebar shows them: the lead's total is their sum, so the three never disagree */
  counts: Map<PaneId, number>;
  /** the dictation key's name ("Right Alt"): the Dictation › Shortcut hit shows it, as the Mac shows Fn */
  dictKey: string;
}) {
  const [more, setMore] = useState<Set<string>>(new Set());
  const total = [...counts.values()].reduce((a, n) => a + n, 0);
  const q = query.trim();
  const L = lang();
  const idx = (p: PaneId, row: string | null) => stops.findIndex((s) => s.pane === p && s.row === row);
  return (
    <div className="st-page" data-testid="settings-results">
      <div className="st-col">
        <h1 className="st-title">{S('settings.search.title_query', q)}</h1>
        {!groups.length ? (
          // the Mac's empty state: the query stays the title; a magnifier hangs left of "No results", the hint,
          // the common searches as links, and Clear Search as a real button
          <div className="st-none">
            <Icon name="search" size={20} />
            <div className="st-none-body">
              <div className="title">{S('settings.search.none.title_short')}</div>
              <div>{S('settings.search.none.hint')}</div>
              <div className="try">
                <span>{S('settings.search.none.common')}</span>
                {SUGGESTIONS.map((k, i) => (
                  <span key={k}>
                    {i > 0 && <span aria-hidden> · </span>}
                    <TextLink ink onClick={() => setQuery(S(k))}>{S(k)}</TextLink>
                  </span>
                ))}
              </div>
              <button className="st-none-clear" onClick={clear}>{S('settings.search.clear')}</button>
            </div>
          </div>
        ) : (
          <>
            <div className="st-results-lead">
              <span>{total === 1 ? S('settings.search.count_only.one') : S('settings.search.count_only', total)}</span>
              {total > 1 && (
                <span className="st-keyhint"><Keys label={['↑', '↓']} /> {S('settings.search.hint.choose')} <Keys label="Enter" /> {S('settings.search.hint.open')}</span>
              )}
            </div>
            {groups.map((g) => {
              const p = pane(g.pane)!;
              const { name, tab } = whereOf(g);
              const all = more.has(g.pane);
              const hits = g.paneHit && !all ? g.hits.slice(0, 6) : g.hits;
              return (
                <section key={g.pane} className="st-rgroup">
                  <h2 className="st-rhead"><Icon name={p.icon} size={16} />{name}<span className="st-rcount">{i18n().formatNumber(counts.get(g.pane) ?? g.hits.length)}</span></h2>
                  {g.paneHit && (() => {
                    const k = idx(g.pane, null);
                    const why = paneReason(g.pane, q, L);
                    return (
                      <button className={`st-hit ${sel === k ? 'sel' : ''}`} onMouseMove={() => setSel(k)} onClick={() => open(k)}>
                        <span className="st-hit-text"><span className="st-hit-title"><Marked text={p.page ? t('settings.search.open_options', { a: S(p.title) }) : S('settings.search.open_pane', S(p.title))} q={q} /></span>{why && <span className="why">{why}</span>}</span>
                        <Icon name="chevron-right" size={14} />
                      </button>
                    );
                  })()}
                  {hits.map((h) => {
                    const e = h.entry;
                    const k = idx(g.pane, e.id);
                    const why = reason(e, q, L);
                    const sec = e.section && e.kind !== 'section' ? textIn(SECTIONS[e.section], L) : undefined;
                    const key = e.id === 'shortcuts.dictation_key' || e.id === 'dictation.key' ? dictKey : e.id.startsWith('shortcuts.') ? hotkeys.find((r) => `shortcuts.${r.action}` === e.id)?.label : undefined;
                    // a section's name only where it tells two hits apart, never the pane's own name again
                    // on another tab than the group's: says which
                    const where = tabOf(e.id) !== tab ? tabOf(e.id) : (!key && sec && sec !== S(p.title) && g.hits.filter((x) => x.entry.section === e.section).length === 1 ? sec : null);
                    return (
                      <div key={e.id} className="st-hitwrap">
                        <button className={`st-hit ${sel === k ? 'sel' : ''} ${ACTIONS.has(e.id) ? 'action' : ''}`} onMouseMove={() => k >= 0 && setSel(k)} onClick={() => (k >= 0 ? open(k) : undefined)}
                          aria-label={S('settings.search.result.ax', textIn(e.title, L) ?? e.id, name)}>
                          <span className="st-hit-text">
                            <span className="st-hit-title"><Marked text={textIn(e.title, L) ?? ''} q={q} /></span>
                            {why && !key && <span className="why">{why}</span>}
                          </span>
                          {key ? <KeyCaps label={key} action={e.id.replace(/^(shortcuts|dictation)\./, '').replace(/^key$/, 'dictation_key')} /> : where ? <span className="where">{where}</span> : null}
                        </button>
                      </div>
                    );
                  })}
                  {g.paneHit && g.hits.length > 6 && (
                    <TextLink ink onClick={() => setMore((m) => {
                      const n = new Set(m);
                      if (all) n.delete(g.pane);
                      else n.add(g.pane);
                      return n;
                    })}>{all ? S('settings.search.fewer') : S('settings.search.more', g.hits.length - 6)}<Icon name={all ? 'chevron-up' : 'chevron-down'} size={12} /></TextLink>
                  )}
                </section>
              );
            })}
          </>
        )}
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ General

/** A capability's glyph (the sidebar's, Home's, the Welcome's). */
/** the pane with a capability's own settings (catalog.ts PANES) */
const CAP_PANE: Record<Capability, PaneId> = { dictation: 'dictation', cards: 'cards', screen_text: 'screentext', recording: 'recording', phone: 'phone' };
export const CAP_ICON: Record<Capability, 'character-cursor' | 'cards' | 'text-viewfinder' | 'record' | 'devices'> = {
  dictation: 'character-cursor',
  cards: 'cards',
  screen_text: 'text-viewfinder',
  recording: 'record',
  phone: 'devices',
};

function GeneralPane({ status, cfg, save, onToast, onLang, onWelcome, checkUpdates, off, shown }: {
  status: AppStatus;
  cfg: Record<string, any>;
  save: (patch: Record<string, unknown>) => Promise<void>;
  onToast: (m: string) => void;
  onLang: (lang: string) => void;
  onWelcome?: () => void;
  checkUpdates: number;
  off: Off;
  shown: (e: Entry) => boolean;
}) {
  const [login, setLogin] = useState<LoginItem | null>(null);
  const [loginErr, setLoginErr] = useState(false);
  const [update, setUpdate] = useState<{ configured: boolean; text?: string; found?: string | null; busy?: boolean }>({ configured: false });
  const [contract, setContract] = useState<'skill_older' | 'app_older' | null>(null);
  useEffect(() => {
    api.loginItem().then(setLogin, () => {});
    // Check for Updates… only where this build can update itself (the Mac: Sparkle with a key); a version the
    // background check found is named at once
    api.updateState().then((r) => setUpdate({ configured: r.configured, found: r.pending, text: r.pending ? S('win.about.updates.available', r.pending) : undefined }), () => {});
    api.appContract().then((c) => setContract(c.mismatch), () => {});
    return listen<{ done?: number; total?: number | null; error?: string }>('update://progress', (p) =>
      setUpdate((u) => ({ ...u, busy: !p.error, text: p.error ? S('win.about.updates.failed') : S('win.update.downloading') })));
  }, []);
  const check = useCallback(async () => {
    setUpdate((u) => ({ ...u, busy: true, text: S('win.about.updates.checking') }));
    try {
      const r = await api.updateCheck();
      setUpdate({ configured: r.configured, found: r.version ?? null, text: r.available ? S('win.about.updates.available', r.version ?? '') : S('win.about.updates.latest') });
    } catch {
      setUpdate((u) => ({ ...u, busy: false, text: S('win.about.updates.failed') }));
    }
  }, []);
  useEffect(() => {
    if (checkUpdates) check();
  }, [checkUpdates, check]);

  const language = cfg.lang === 'zh' ? 'zh-Hans' : ['en', 'zh-Hans'].includes(cfg.lang) ? cfg.lang : 'auto';
  const rec = cfg.record ?? {};
  const liveText = rec.live_text !== false;
  const has = (id: string) => shown(ENTRIES.find((e) => e.id === id)!);
  return (
    <Page id="general">
      {/* the five capabilities, each with its switch: an off one is one click from back (capabilities.md) */}
      <Group id="general.features" footer={S('settings.general.features.footer')}>
        {CAPS.filter((c) => has(`general.feature.${c}`)).map((c) => (
          <Row key={c} id={`general.feature.${c}`} icon={CAP_ICON[c]}>
            {/* each feature's settings are on its own page: from here too */}
            {!off.has(c) && <button aria-label={t('home.row.options', { a: t(`feature.${c}`) })} onClick={() => openSettings(CAP_PANE[c])}>{S('settings.general.features.open')}</button>}
            <Switch on={!off.has(c)} label={S(`feature.${c}`)} set={(v) => void setCapability(c, v).catch((e) => onToast(String(e)))} />
          </Row>
        ))}
      </Group>

      <Group id="general.app">
        {login?.supported && (
          <Toggle id="general.login" on={login.enabled} detail={loginErr ? S('settings.general.login_failed') : undefined} warn={loginErr}
            set={(v) => api.setLoginItem(v).then((l) => (setLogin(l), setLoginErr(l.enabled !== v)), () => setLoginErr(true))} />
        )}
        <Row id="general.language">
          <Popup label={S('settings.general.language')} value={language} dividers={[1]}
            choices={[['auto', S('settings.general.language.system')], ['en', 'English'], ['zh-Hans', '简体中文']]}
            onChange={async (v) => {
              await save({ lang: v === 'auto' ? null : v });
              onLang(v);
            }} />
        </Row>
        {/* the words at the top of the screen while you speak: dictation's and the voice note's alike */}
        {has('general.live_text') && <Toggle id="general.live_text" on={liveText} set={(v) => save({ record: { live_text: v ? null : false } })} />}
        <Toggle id="general.island_idle" on={cfg.app?.island_idle === true} set={(v) => save({ app: { ...(cfg.app ?? {}), island_idle: v ? true : null } })} />
        <Toggle id="general.notify_done" on={cfg.notify?.done !== false} set={(v) => save({ notify: { ...(cfg.notify ?? {}), done: v } })} />
      </Group>

      {/* About, as one quiet line: the version, then the rarely needed ways on; a skill / app mismatch above it */}
      <div className="st-about st-about-line" data-setting="general.about" data-kind="section">
        {contract && (
          <div className="st-about-warn">
            <span className="st-warn">{S(`app.contract.${contract}`)}</span>
            <TextLink ink onClick={() => api.appContractHelp()}>{S('app.contract.how')}</TextLink>
          </div>
        )}
        <span>{S('settings.general.about.version', status.version)}</span>
        {update.configured && !contract && (
          <>
            <span aria-hidden>·</span>
            {update.found ? (
              <TextLink ink onClick={() => api.updateInstall()}>{S('win.update.install')}</TextLink>
            ) : (
              <TextLink ink onClick={check}>{S('app.menu.updates')}</TextLink>
            )}
          </>
        )}
        {update.text && <span>{update.text}</span>}
        <span aria-hidden>·</span>
        <TextLink onClick={() => api.openUrl(guideURL()).catch((e) => onToast(String(e)))}>{S('settings.general.help')}</TextLink>
        {onWelcome && (
          <>
            <span aria-hidden>·</span>
            <TextLink onClick={onWelcome}>{S('settings.general.assistant.link')}</TextLink>
          </>
        )}
      </div>
    </Page>
  );
}

// ------------------------------------------------------------------ Cards, Recording & Projects

/** Cards → Settings: taking a snap, the voice note, what a
 *  dragged card carries. The snap and drag rows are Windows' (its screenshot cards and card drag). */
export function CardsPane({ cfg, save, win }: { cfg: Record<string, any>; save: (patch: Record<string, unknown>) => Promise<void>; win: boolean }) {
  const rec = cfg.record ?? {};
  const voice = rec.voice ?? {};
  // what a card dragged into an app carries: one choice over three settings (GeneralPane.swift's CardDragMode)
  const cardDrag = rec.drag_caption === true ? 'caption' : rec.smart_paste === false ? 'picture' : 'paste';
  const setCardDrag = (m: string) =>
    save({ record: { smart_paste: m === 'paste' ? null : false, drag_caption: m === 'caption' ? true : null, drag_copy_note: m === 'picture' ? false : null } });
  return (
    <Page id="cards">
      {win && (
        <Group id="cards.snaps">
          <Toggle id="cards.collect" on={rec.collect_system_shots === true} set={(v) => save({ record: { collect_system_shots: v ? true : null } })} />
          <Toggle id="cards.snap_sound" on={rec.snap_sound === true} set={(v) => save({ record: { snap_sound: v ? true : null } })} />
        </Group>
      )}
      <Group id="cards.voice">
        <Row id="cards.voice_end_on_pause">
          <Popup label={S('settings.general.voice_end_on_pause')} value={voice.end_on_pause === true}
            choices={[[false, S('settings.general.voice_end.key')], [true, S('settings.general.voice_end.pause')]]}
            onChange={(v) => save({ record: { voice: { ...voice, end_on_pause: v ? true : undefined } } })} />
        </Row>
      </Group>
      {win && (
        <Group id="cards.drag">
          <Row id="cards.card_drag">
            <Popup label={S('settings.general.card_drag')} value={cardDrag} choices={(['paste', 'caption', 'picture'] as const).map((m) => [m, S(`settings.general.card_drag.${m}`)] as [string, string])}
              onChange={setCardDrag} />
          </Row>
          {/* an agent app (Codex, Cursor, WorkBuddy…: the list in Settings → Agents → Dragging Cards) gets the picture's
              path and the note, as a terminal does (record.agent_drag "paths", the default), or what the row above says
              ("same") */}
          <Row id="cards.agent_drag">
            <Popup label={S('settings.general.agent_drag')} value={rec.agent_drag === 'same' ? 'same' : 'paths'}
              choices={(['paths', 'same'] as const).map((m) => [m, S(`settings.general.agent_drag.${m}`)] as [string, string])}
              onChange={(m) => save({ record: { agent_drag: m === 'same' ? 'same' : null } })} />
          </Row>
          <Toggle id="cards.drag_note_file" on={rec.drag_note_file === true} set={(v) => save({ record: { drag_note_file: v ? true : null } })} />
        </Group>
      )}
    </Page>
  );
}

/** Settings → Recording & Projects: the recording itself, what becomes of it — record.countdown / system_audio /
 *  process, as the Mac writes them (capture reads them at the next recording) —, then the projects (one pane since
 *  2026-12-11). */
function RecordingPane({ cfg, save, onToast, intoShown }: {
  cfg: Record<string, any>;
  save: Save;
  onToast: (m: string) => void;
  /** where new snaps and voice notes go: Cards' row, gone with it */
  intoShown: boolean;
}) {
  const rec = cfg.record ?? {};
  return (
    <Page id="recording">
      <Group id="recording.capture">
        <Row id="recording.countdown">
          <Popup label={S('app.menu.countdown')} value={[0, 3, 5].includes(rec.countdown) ? rec.countdown : 3}
            choices={[[0, S('app.menu.countdown.none')], [3, S('app.menu.countdown.seconds', 3)], [5, S('app.menu.countdown.seconds', 5)]]}
            onChange={(v) => save({ record: { countdown: v } })} />
        </Row>
        <Toggle id="recording.system_audio" on={rec.system_audio === true} set={(v) => save({ record: { system_audio: v } })} />
      </Group>
      <Group id="recording.items">
        <Row id="recording.after_recording">
          <Popup label={S('settings.general.after_recording')} value={rec.process === 'off' ? 'off' : 'auto'}
            choices={[['auto', S('app.menu.after.organize')], ['off', S('app.menu.after.keep')]]} onChange={(v) => save({ record: { process: v } })} />
        </Row>
      </Group>
      <Projects onToast={onToast} intoShown={intoShown} />
    </Page>
  );
}

// ------------------------------------------------------------------ Shortcuts

function stateText(r: { result: string; of?: string; action?: string; name?: string; hint_url?: string; label?: string }, platform: AppStatus['platform']): string {
  switch (r.result) {
    case 'duplicate':
      return S('capture.keys.duplicate', S(shortcutTitle(r.of ?? r.action ?? '')));
    case 'system': {
      // the key the user pressed, and what Windows does with it, in their language (hotkeys.rs names it in English)
      const app = r.name ? S((`win.keys.app.${r.name.toLowerCase().replace(/[^a-z]+/g, '_').replace(/^_|_$/g, '')}`) as Key) : '';
      const name = app && !app.startsWith('win.keys.app.') ? app : r.name ?? '';
      return r.label ? S('win.keys.system_named', r.label, name) : S('win.keys.system', name);
    }
    case 'taken':
      return S('capture.keys.failed');
    case 'invalid':
      return S('win.keys.invalid', platform === 'win' ? 'Win' : 'Super');
    case 'portal':
      return S('win.keys.portal');
    case 'pending':
      return S('win.keys.pending');
    case 'manual':
      return S('win.keys.manual', r.hint_url ?? 'blurt://record');
    default:
      return '';
  }
}

/** A shortcut in Settings: its keys, the key itself in its action's colour (keyTone); `state` while it is being set. */
export function KeyCaps({ label, action, state }: { label: string; action?: string; state?: 'pending' | 'refused' }) {
  return <Keys label={label} size={12} tone={keyTone(action ?? '')} className={state && `st-caps ${state}`} />;
}

function KeyField({ row, pending, refused, onSet, onAsk, onRecording }: {
  row: HotkeyRow;
  /** the keys just pressed, waiting on Swap / Cancel: shown in the field, tinted */
  pending?: string | null;
  onSet: (combo: string) => Promise<HotkeyResult>;
  onAsk: (r: HotkeyResult, combo: string) => void;
  /** keys Windows keeps that were just refused: shown for a moment, then the field is back to its keys */
  refused?: string | null;
  onRecording?: (on: boolean) => void;
}) {
  const [rec, setRec] = useState(false);
  const [held, setHeld] = useState('');
  // the new keys while GNOME asks about them
  const [sent, setSent] = useState<string | null>(null);
  const off = row.spec === 'off';
  // while it records, Blurt's own global hotkeys stand down, or pressing a key another action holds would fire that
  // action instead of reaching this field (the Mac's HotkeySettings: `Hotkeys.shared.suspended`)
  useEffect(() => {
    onRecording?.(rec);
    if (!rec) return setHeld('');
    void api.suspendShortcuts(true).catch(() => {});
    return () => void api.suspendShortcuts(false).catch(() => {});
  }, [rec]);
  const mods = (e: React.KeyboardEvent) => [e.ctrlKey && 'Ctrl', e.altKey && 'Alt', e.shiftKey && 'Shift', e.metaKey && (onLinux() ? 'Super' : 'Win')].filter(Boolean).join('+');
  return (
    <button className={`st-key ${rec ? 'rec' : ''} ${off && !rec ? 'off' : ''} ${pending || sent ? 'pending' : ''} ${refused ? 'refused' : ''}`}
      aria-label={`${S(shortcutTitle(row.action))}: ${row.label || S('capture.keys.none')}`}
      data-testid={`hotkey-${row.action}`}
      onClick={() => setRec(true)} onBlur={() => setRec(false)}
      onKeyUp={(e) => rec && setHeld(mods(e))}
      onKeyDown={async (e) => {
        if (!rec) return;
        e.preventDefault();
        if (e.key === 'Escape') return setRec(false);
        if (e.key === 'Backspace' || e.key === 'Delete') {
          setRec(false);
          await onSet('off');
          return;
        }
        const c = comboFromEvent(e);
        // modifiers only so far: show them as they're held
        if (!c) return setHeld(mods(e));
        setRec(false);
        if (onLinux()) setSent(comboLabel(c, 'gnome'));
        const r = await onSet(c).finally(() => setSent(null));
        if (r.result !== 'ok' && r.result !== 'declined') onAsk(r, c);
      }}>
      {rec ? (
        <>
          {held ? <KeyCaps label={held} /> : <span className="st-key-type">{S('capture.keys.type')}</span>}
          <Keys label="Esc" />
        </>
      ) : refused ? (
        <KeyCaps label={refused} state="refused" />
      ) : pending || sent ? (
        <KeyCaps label={(pending || sent)!} action={row.action} state="pending" />
      ) : row.label ? (
        <KeyCaps label={row.label} action={row.action} />
      ) : (
        <span className="st-key-none">{S('capture.keys.none')}</span>
      )}
    </button>
  );
}

function ShortcutsPane({ s, status, reload, goDictation, off }: { s: Settings; status: AppStatus; reload: () => Promise<unknown>; goDictation: () => void; off: Off }) {
  const [ask, setAsk] = useState<{ action: string; r: HotkeyResult; combo: string } | null>(null);
  // a refused key stays in its field for a moment (the Mac's), then the field is back to its own keys
  const [refused, setRefused] = useState<{ action: string; label: string } | null>(null);
  useEffect(() => {
    if (!refused) return;
    const h = setTimeout(() => setRefused(null), 2500);
    return () => clearTimeout(h);
  }, [refused]);
  // Swap / Cancel from the keyboard while the question is up: Enter swaps, Esc cancels
  useEffect(() => {
    if (!ask || ask.r.result !== 'duplicate' || !ask.r.action) return;
    const k = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        setAsk(null);
      } else if (e.key === 'Enter') {
        e.preventDefault();
        void swap();
      }
    };
    // before the window's own Esc, which leaves Settings
    addEventListener('keydown', k, true);
    return () => removeEventListener('keydown', k, true);
  }, [ask]);
  const rows = new Map(s.hotkeys.map((r) => [r.action, r]));
  const portal = s.wayland && s.hotkey_mode === 'portal';
  const set = async (a: string, c: string) => {
    const r = await api.setShortcut(a, c);
    await reload();
    if (r.result === 'ok') setAsk(null);
    return r;
  };
  // the keys another action holds: swap them (the Mac's "Swap with …?"), or take them when this one had none
  const swap = async () => {
    if (!ask?.r.action) return;
    if (portal) {
      // one question for both
      await api.swapShortcut(ask.action, ask.combo, ask.r.action).catch(() => {});
      setAsk(null);
      return void (await reload());
    }
    const mine = rows.get(ask.action)?.spec ?? 'off';
    await api.setShortcut(ask.action, 'off');
    await api.setShortcut(ask.r.action, mine);
    await api.setShortcut(ask.action, ask.combo);
    setAsk(null);
    await reload();
  };
  const d = s.config.record?.dictation ?? {};
  const win = status.platform === 'win';
  const { dictation, screenText, portalKey } = builds(status);
  return (
    <Page id="shortcuts" lead={<span>{S('capture.keys.field_help')}</span>}>
      {portal && <p className="st-lead">{S('win.keys.portal_note')}</p>}
      {portal && s.hotkeys.some((r) => r.result === 'unbound') && (
        <div className="st-notice warn" role="status" data-testid="shortcuts-unbound">
          <Icon name="warning" size={16} />
          <span className="grow">{t(unboundText(s.hotkeys))}</span>
          <button className="primary" onClick={() => void api.askShortcuts().then(reload, () => {})}>{t('home.keys.add')}</button>
        </div>
      )}
      {SHORTCUT_SECTIONS.map((sec) => {
        // an off capability's keys aren't held, so they aren't listed (Open Blurt is nobody's: always there)
        const actions = sec.actions.filter((a) => rows.has(a) && (screenText || (a !== 'text' && a !== 'translate')) && !off.has(owner(a)!));
        if (sec.section === 'shortcuts.dictation' && (!dictation || off.has('dictation'))) return null;
        if (!actions.length && sec.section !== 'shortcuts.dictation') return null;
        return (
          <Group key={sec.section} id={sec.section}>
            {sec.section === 'shortcuts.dictation' && (
              <Row id="shortcuts.dictation_key" detail={<TextLink ink onClick={goDictation}>{S('win.keys.dictation')}</TextLink>}>
                <span className="st-key static">{portalKey === '' ? <span className="st-key-none">{S('dictation.key.portal.unset')}</span> : <KeyCaps label={portalKey ?? dictKeyOf(d)} action="dictation_key" />}</span>
              </Row>
            )}
            {actions.map((a) => {
              const r = rows.get(a)!;
              const asking = ask?.action === a ? ask : null;
              const bad = ['duplicate', 'system', 'taken', 'invalid', 'manual'].includes(r.result);
              const other = asking?.r.action;
              const swapping = asking?.r.result === 'duplicate' && !!other;
              const pressed = asking ? comboLabel(asking.combo, win ? 'win' : 'gnome') : '';
              // the swap question is a choice, not a warning: secondary ink, two inline text actions (the Mac's
              // s24_shortcut_swap_ask); a refusal keeps the attention colour and its mark
              const line = asking
                ? swapping
                  ? rows.get(a)?.spec === 'off'
                    ? S('capture.keys.move.ask_outcome', S(shortcutTitle(other!)) ?? other, asking.r.label ?? asking.combo)
                    : S('capture.keys.swap.ask_outcome', S(shortcutTitle(other!)), rows.get(a)?.label ?? '')
                  : stateText({ ...asking.r, label: pressed }, status.platform)
                : bad
                  ? stateText(r, status.platform)
                  : undefined;
              const detail = swapping ? (
                <span className="st-ask">
                  <span>{line}</span>
                  <button type="button" className="st-ask-ok" onClick={swap}>{S(rows.get(a)?.spec === 'off' ? 'capture.keys.move.ok' : 'capture.keys.swap.ok')}</button>
                  <button type="button" className="st-ask-no" onClick={() => setAsk(null)}>{S('capture.keys.swap.cancel')}</button>
                </span>
              ) : line;
              return (
                <Row key={a} id={`shortcuts.${a}`} detail={detail} warn={!!line && !swapping}>
                  <KeyField row={r} pending={swapping ? pressed : null} refused={refused?.action === a ? refused.label : null}
                    onSet={(c) => set(a, c)}
                    onAsk={(res, combo) => {
                      setAsk({ action: a, r: res, combo });
                      if (res.result !== 'duplicate') setRefused({ action: a, label: comboLabel(combo, win ? 'win' : 'gnome') });
                    }} />
                </Row>
              );
            })}
          </Group>
        );
      })}
      <div className="st-about st-restore" data-setting="shortcuts.restore">
        <button onClick={async () => {
          // one write: set one at a time, a swapped pair would refuse each other's default as taken
          await api.resetShortcuts().catch(() => {});
          setAsk(null);
          await reload();
        }}>{S('capture.keys.restore')}</button>
      </div>
    </Page>
  );
}

// ------------------------------------------------------------------ Projects

/** "C:\Users\ann\code\acme-web" → "…\code\acme-web" (the full path is the tooltip; the Mac's "/…/proj/x") */
function shortPath(p: string): string {
  const parts = p.split(/[\\/]/).filter(Boolean);
  return parts.length > 2 ? `…\\${parts.slice(-2).join('\\')}` : p;
}

/** The projects (the Mac's ProjectsPane): the folders, each a quiet row — its folder in its own colour, the
 *  name, the path shortened — with nothing at rest; a ⋯ at the row's end on hover (and the same menu on a right-click)
 *  holds Show in File Explorer and Send New Snaps Here. The header keeps Add Project Folder… and a ⋯ for Show
 *  Unassigned in File Explorer. "New ones go to" below is the one control for where snaps go. */
function Projects({ onToast, intoShown }: { onToast: (m: string) => void; intoShown: boolean }) {
  const [list, setList] = useState<ProjectList | null>(null);
  const [menuAt, setMenuAt] = useState<{ entries: MenuEntry[]; at: MenuAt } | null>(null);
  const load = useCallback(() => api.projects().then(setList, (e) => onToast(String(e))), [onToast]);
  useEffect(() => {
    load();
    return listen('projects://changed', () => load());
  }, [load]);
  if (!list) return null;
  const current = list.current === 'auto' || !list.current ? 'inbox' : list.current;
  const use = (id: string) => api.useProject(id === 'inbox' ? 'auto' : id).then(load, (e) => onToast(String(e)));
  const projects = [...list.projects].sort((a, b) => (b.last_used ?? '').localeCompare(a.last_used ?? ''));
  const rowMenu = (p: ProjectList['projects'][number]): MenuEntry[] => [
    { label: revealLabel(), run: () => api.reveal(p.path).catch((e) => onToast(String(e))) },
    { label: S('settings.projects.make_current'), checked: current === p.id, disabled: !p.exists || current === p.id, run: () => use(p.id) },
  ];
  const headMenu: MenuEntry[] = [{ label: S('settings.general.open_unassigned'), run: () => api.reveal(list.inbox.path).catch((e) => onToast(String(e))) }];
  return (
    <>
      <Group id="projects.list" title={S('settings.projects.list_heading')} footer={S('settings.general.projects.hint')}
        accessory={<span className="st-ctl">
          <button className="link st-more st-more-on" aria-label={S('settings.general.open_unassigned')} title={S('settings.general.open_unassigned')}
            onClick={(e) => setMenuAt({ entries: headMenu, at: { x: 0, y: 0, anchor: e.currentTarget } })}><Icon name="more" size={14} /></button>
          <button onClick={() => api.openFolder().catch((e) => onToast(String(e)))}>{S('settings.projects.add')}</button>
        </span>}>
        {projects.map((p) => (
          <div key={p.id} className="st-proj" title={p.path} onContextMenu={(e) => {
            e.preventDefault();
            setMenuAt({ entries: rowMenu(p), at: { x: e.clientX, y: e.clientY } });
          }}>
            <Line icon="folder" glyph={p.exists ? <ProjectGlyph id={p.id} size={16} /> : undefined} title={p.name} detail={p.exists ? shortPath(p.path) : S('win.projects.missing')} warn={!p.exists}>
              <button className="link st-more" aria-label={S('agents.more.named', p.name)} onClick={(e) => setMenuAt({ entries: rowMenu(p), at: { x: 0, y: 0, anchor: e.currentTarget } })}>
                <Icon name="more" size={14} />
              </button>
            </Line>
          </div>
        ))}
      </Group>
      {intoShown && (
        <Group id="projects.capture">
          <Row id="projects.capture_into">
            <Popup label={S('settings.general.capture_into')} value={current} wide dividers={projects.length ? [1] : []}
              choices={[['inbox', S('settings.general.none')], ...projects.filter((p) => p.exists).map((p) => [p.id, p.name] as [string, string])]}
              onChange={use} />
          </Row>
        </Group>
      )}
      {menuAt && <Menu entries={menuAt.entries} at={menuAt.at} onClose={() => setMenuAt(null)} />}
    </>
  );
}

// ------------------------------------------------------------------ Privacy

/** Settings → Privacy (the Mac's PrivacyPane): the lead with its two ways on (Models, where the files are), then the
 *  microphone as the Mac's permission row — what it's for (or the device), and at its end the state: a check and
 *  "Allowed", or the attention mark and "Off" with Windows Settings… only then. */
function PrivacyPane({ go }: { go: (p: PaneId, row?: string | null) => void }) {
  const [mic, setMic] = useState<MicState | null>(null);
  const load = () => api.mic().then(setMic, () => setMic(null));
  useEffect(() => {
    load();
    // back from Windows Settings: look again
    const f = () => load();
    window.addEventListener('focus', f);
    return () => window.removeEventListener('focus', f);
  }, []);
  const off = mic?.access === 'denied';
  const none = !!mic && !mic.device;
  return (
    <Page id="privacy" lead={<span className="st-privacy-lead">
      <span>{S('win.privacy.lead_short')}</span>{' '}
      <TextLink ink onClick={() => go('speech')}>{S('win.privacy.models_link')}</TextLink>
      <span aria-hidden> · </span>
      <TextLink ink onClick={() => go('storage')}>{S('win.privacy.files_link')}</TextLink>
    </span>}>
      {mic?.supported !== false && (
        <Group id="privacy.permissions">
          <Row id="privacy.mic" icon="mic" detail={off ? S('win.privacy.mic.off') : none ? S('win.privacy.mic.none') : mic?.device ? `${mic.device} · ${S('win.privacy.mic.why')}` : S('win.privacy.mic.why')} warn={off || none}>
            {mic && !off && mic.device ? (
              <span className="st-state good"><OkMark />{S('settings.kit.allowed')}</span>
            ) : (
              <button onClick={() => api.micSettings()}>{S('win.privacy.open')}</button>
            )}
          </Row>
        </Group>
      )}
    </Page>
  );
}
