// Home (the Mac's MainWindow/HomePage.swift + HomeViews.swift; docs/design/capabilities.md §5.5): the main window's first
// page. Top to bottom:
//   the search     one field for everything the page can list — dictations, cards, text from the screen, every recording
//                  and items (Ctrl+F, /, or just typing) —; the rows under it are the results while it holds a word, looked
//                  for a moment after the last key; a kind with more than fits has its "Show All …" under them
//   the keys       the shortcuts in one row, each with its name, only those that are set; a click does what the key does
//   a line         for each thing that stops a feature (a key another app has, no speech model, screenshots not allowed),
//                  with the button that fixes it. Only that: no offers, no set-up reminders, no switches
//   recent         one timeline of what was made with the features that are on, newest first by day. Under the pointer a
//                  row has its one button (Copy; Open for an item) in the time's place; a double click opens it (home.ts
//                  `opens`: never what costs something, as organising a recording does). Nothing yet: the key to press
// The keyboard: ↑ ↓ line by line, ← → along the keys (home.ts `walk`), Tab with the timeline as one stop, Enter as a double
// click, Ctrl+C copies, Esc empties the search or lets go of the row, a letter goes to the search.
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { flushSync } from 'react-dom';
import { Icon } from '@blurt/icons';
import { keysOf, keyTone } from '@blurt/ui';
import { Keys, KindIcon } from '@blurt/ui/react';
import { api, listen, type AppStatus, type CardInfo, type DictationHistory, type HotkeyRow, type ItemRow, type ScreenTextEntry } from '../api';
import { FEED_LIMIT, feedDays, feedId, mergeFeed, phoneNeedsAttention, SHOWN_KEYS, type Capability, type FeedEntry, type FeedKind } from '../capabilities';
import { wordless } from '../cards';
import * as D from '../dictation';
import { boundKeyName } from '../dictkey';
import { closing, found, homeKeys, notAdded, opens, unboundText, walk } from '../home';
import { printed, sharedModifiers } from '../keyboardart';
import { i18n, t } from '../i18n';
import type { Place } from '../places';
import { useRemoteStatus } from '../settings/phone';
import { keyInText } from '../util';
import { AppTile, exeOf } from './DictationView';
import { useMenu, type MenuEntry } from './Menu';
import { inlineAction, type Recording } from '../recordings';
import { actionLabel, recClick, recLength, recMenu, recStateText, recTip, recTitle, runRecAction, type RecHandlers } from './Recordings';
import { mb, ModelProgress, useDictationModels } from './ModelDownload';
import { useOff } from './useCapabilities';
import './pages.css';

const BAD = new Set(['taken', 'duplicate', 'system', 'invalid']);
/** "Today", "Yesterday", a weekday within the week, else the date. */
function dayLabel(day: number): string {
  const d = new Date(day * 1000);
  const now = new Date();
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() / 1000;
  const days = Math.round((start - day) / 86400);
  if (days <= 0) return t('dictation_page.today');
  if (days === 1) return t('dictation_page.yesterday');
  const loc = i18n().locale;
  if (days < 7) return new Intl.DateTimeFormat(loc, { weekday: 'long' }).format(d);
  return new Intl.DateTimeFormat(loc, { month: 'long', day: 'numeric', year: d.getFullYear() === now.getFullYear() ? undefined : 'numeric' }).format(d);
}
const clock = (time: number) => new Intl.DateTimeFormat(i18n().locale, { hour: 'numeric', minute: '2-digit' }).format(new Date(time * 1000));

const cardKey = (c: CardInfo) => `${c.session ?? ''}#${c.n}`;

/** The search looks this long after the last key (as on the Mac): not everything again at every one. */
const SEARCH_MS = 120;

/** The page's list of every kind, as read; what shows of it is `rows` below. */
interface Lists {
  dict: DictationHistory | null;
  cards: CardInfo[];
  texts: ScreenTextEntry[];
}

export function HomePage({ status, hotkeys, onGo, onReveal, onToast, onSettings, onSnap, onRecord, tick, recordings, onSearch, recAgent, recHandlers }: {
  status: AppStatus;
  hotkeys: HotkeyRow[];
  /** `search`: what the page is to look for (a search's “Show All …”) */
  onGo: (p: Place, search?: string) => void;
  onReveal: (uid: string) => void;
  onToast: (m: string) => void;
  onSettings: (pane: string) => void;
  onSnap: () => void;
  onRecord: () => void;
  /** the window's refresh tick (items changed) */
  tick: number;
  /** the recordings with their state (App: recordings_list + the jobs) */
  recordings: Recording[];
  /** a search started: `recordings` is to have the older ones too */
  onSearch: () => void;
  /** an agent can organise in the background (null: not known yet) */
  recAgent: boolean | null;
  recHandlers: RecHandlers;
}) {
  const { off } = useOff();
  const remote = useRemoteStatus();
  const menu = useMenu();
  const built = { dictation: status.features?.dictation ?? status.platform === 'win', screen_text: status.features?.screen_text ?? status.platform === 'win' };
  const has = (c: Capability) => !off.has(c) && (c !== 'dictation' || built.dictation) && (c !== 'screen_text' || built.screen_text);
  const [cfg, setCfg] = useState<Record<string, any> | null>(null);
  const dict = useDictationModels();
  const [shotsAllowed, setShotsAllowed] = useState(true);
  const [lists, setLists] = useState<Lists>({ dict: null, cards: [], texts: [] });
  /** the items, and the search they answer ("": the newest) */
  const [items, setItems] = useState<{ q: string; rows: ItemRow[] }>({ q: '', rows: [] });
  const [loaded, setLoaded] = useState(false);
  const [changed, setChanged] = useState(0);
  /** the field's text, and what of it is looked for (SEARCH_MS behind; emptied, at once) */
  const [typed, setTyped] = useState('');
  const [query, setQuery] = useState('');
  useEffect(() => {
    if (!typed.trim()) return setQuery('');
    const h = setTimeout(() => setQuery(typed), SEARCH_MS);
    return () => clearTimeout(h);
  }, [typed]);
  const terms = useMemo(() => D.queryTerms(query), [query]);
  const searching = terms.length > 0;
  useEffect(() => {
    if (searching) onSearch();
  }, [searching]);
  /** failed dictations whose Retry is running: "Recognizing…" until the history has their text */
  const [retrying, setRetrying] = useState<Set<string>>(new Set());
  /** the row chosen (a click, the arrows), and the one just copied: its button shows the check for 1.2 s */
  const [cursor, setCursor] = useState<string | null>(null);
  const [copied, setCopied] = useState<string | null>(null);
  const root = useRef<HTMLDivElement>(null);
  const field = useRef<HTMLInputElement>(null);

  useEffect(() => {
    api.settings().then((s) => setCfg(s.config), () => {});
  }, [off]);
  // a card, a text from the screen, a take that landed, failed or was retried
  useEffect(() => {
    const again = () => setChanged((n) => n + 1);
    const offs = ['cards://changed', 'screen-text://changed', 'dictation://changed'].map((e) => listen(e, again));
    return () => offs.forEach((o) => o());
  }, []);
  useEffect(() => {
    if (status.platform !== 'gnome' || off.has('screen_text')) return;
    const read = () => void api.screenTextAllowed().then(setShotsAllowed, () => {});
    read();
    // allowed (or taken back) elsewhere: the first snap's own question, Settings
    const offAllowed = listen('screen-text://allowed', read);
    addEventListener('focus', read);
    return () => {
      offAllowed();
      removeEventListener('focus', read);
    };
  }, [status.platform, off.has('screen_text')]);

  const load = useCallback(async () => {
    const [dh, cl, st] = await Promise.all([
      has('dictation') ? api.dictationHistory().catch(() => null) : null,
      has('cards') ? api.cardsList().catch(() => null) : null,
      has('screen_text') ? api.screenTextHistory().catch(() => null) : null,
    ]);
    setLists({ dict: dh, cards: [...(cl?.current ?? []), ...(cl?.history ?? [])].filter((c) => c.wall || c.taken), texts: st?.entries ?? [] });
    setLoaded(true);
  }, [off, built.dictation, built.screen_text]);
  useEffect(() => {
    void load();
  }, [load, tick, changed]);
  const wanted = searching ? query.trim() : '';
  // the items: the newest few, or the search's (the index searches their words; `snippet` is the line that has them)
  useEffect(() => {
    if (off.has('recording')) return setItems({ q: wanted, rows: [] });
    let live = true;
    // (one more than fits says that the list goes on)
    void api.items({ sort: 'created', ascending: false, limit: searching ? FEED_LIMIT + 1 : 10, ...(searching ? { query: wanted } : {}) })
      .then((p) => live && setItems({ q: wanted, rows: p.items }), () => live && setItems({ q: wanted, rows: [] }));
    return () => {
      live = false;
    };
  }, [wanted, off, tick]);
  /** (the newest ones are no search's results, nor the other way round, until the answer is here) */
  const itemRows = useMemo(() => (!!items.q === searching ? items.rows : []), [items, searching]);

  // ---- the timeline
  const sources = useMemo(() => ({
    dictation: new Map((lists.dict?.entries ?? []).map((e) => [e.id, e])),
    card: new Map(lists.cards.map((c) => [cardKey(c), c])),
    text: new Map(lists.texts.map((e) => [e.id, e])),
    recording: new Map(recordings.map((r) => [r.info.dir, r])),
    item: new Map(itemRows.map((i) => [i.uid, i])),
  }), [lists, recordings, itemRows]);
  const feed = useMemo(() => {
    const q = query;
    const dictations: FeedEntry[] = (lists.dict?.entries ?? [])
      // a take that wasn't recognised, its recording kept, is a row too: its action is Retry (DictationRetry.onHome)
      .filter((e) => D.onHome(e, !!lists.dict?.can_retry && !!e.audio_path) && found(q, D.finalText(e), e.raw, D.appName(e)))
      .slice(0, FEED_LIMIT + 1)
      .map((e) => {
        const failed = D.failedNotCancelled(e);
        const len = i18n().formatDuration(Math.round(e.duration || 0), 'clock');
        return {
          kind: 'dictation', key: e.id, time: new Date(e.t).getTime() / 1000,
          source: [t('home.key.dictation'), D.appName(e)].filter(Boolean).join(' · '),
          text: failed ? t('home.entry.failed', { len }) : D.preview(D.finalText(e)),
          ...(failed ? { sub: 'failed' } : {}),
        };
      });
    const cards: FeedEntry[] = lists.cards.filter((c) => found(q, c.text, c.ref)).map((c): FeedEntry => ({
      kind: 'card', key: cardKey(c), time: c.taken ?? c.wall ?? 0,
      source: t(c.ref ? 'home.entry.file' : c.textCard ? 'home.entry.text' : c.kind === 'voice' || !c.src ? 'home.entry.voice' : 'home.entry.snap'),
      text: D.preview(c.text ?? '') || (c.ref ? c.ref.split(/[\\/]/).pop()! : ''),
      // a spoken note without words says why, and can be heard again
      ...(wordless(c) ? { text: t(wordless(c)!.key as Parameters<typeof t>[0]), sub: wordless(c)!.retry ? 'failed' : 'waiting' } : {}),
    }));
    const screenTexts: FeedEntry[] = lists.texts.filter((e) => found(q, e.text, e.source, e.app)).slice(0, FEED_LIMIT + 1).map((e) => ({
      kind: 'screen_text', key: e.id, time: e.time,
      source: [t(e.translated ? 'home.entry.translation' : 'home.entry.copied'), e.app].filter(Boolean).join(' · '),
      text: D.preview(e.text),
    }));
    // "Recording · 3:12 · 2 items" over the first thing said in it
    const recs: FeedEntry[] = recordings.map((r): FeedEntry => ({
      kind: 'recording', key: r.info.dir, time: r.info.created ?? 0,
      source: [t('inbox.mode.video'), recLength(r), recStateText(r)].filter(Boolean).join(' · '),
      text: recTitle(r), sub: r.state.kind,
    })).filter((e) => found(q, e.source, e.text));
    const its: FeedEntry[] = itemRows.map((r) => ({
      kind: 'item', key: r.uid, time: r.created,
      source: [r.item_id, r.project_id === 'inbox' ? t('project.inbox') : r.project_name].filter(Boolean).join(' · '),
      text: r.title, sub: r.kind,
    }));
    return mergeFeed({ dictations, cards, screenTexts, recordings: recs, items: its }, off, FEED_LIMIT, searching ? ['recording'] : []);
  }, [lists, recordings, itemRows, query, searching, off]);

  // ---- the keys
  const hk = (a: string) => hotkeys.find((h) => h.action === a);
  const dictKey = boundKeyName(status, cfg);
  const noModel = !!dict.models && !dict.models.ready;
  const on = homeKeys(off).filter((k) => has(k.cap));
  const keys = on.flatMap((k) => {
    // (GNOME has no key for it, or not yet: left out, as a shortcut that isn't set is)
    if (k.id === 'dictation') return !dictKey ? [] : [{ id: k.id, label: dictKey, dim: noModel, tip: t('feature.dictation.what', { a: keyInText(dictKey, i18n().lang) }) }];
    const h = hk(k.id);
    return h && h.spec !== 'off' && h.label ? [{ id: k.id, label: h.label, dim: BAD.has(h.result) || h.result === 'manual' || h.result === 'pending', tip: t(`welcome.keys.${k.id}`) }] : [];
  });
  // (Alt, Shift in front of every letter is the heaviest thing on a quiet page: said once when it is the same for all)
  const combos = keys.filter((k) => k.id !== 'dictation');
  const shared = combos.length > 1 ? sharedModifiers(combos.map((k) => keysOf(k.label))) : null;
  const keycap = (k: (typeof keys)[number]) => (
    <button key={k.id} type="button" className={`hm-key${k.dim ? ' dim' : ''}`} data-stop={`key:${k.id}`} title={k.tip} aria-label={`${k.label} ${t(`home.key.${k.id}`)}`} data-testid={`home-key-${k.id}`} onClick={() => press(k.id)}>
      <Keys label={shared && k.id !== 'dictation' ? printed(keysOf(k.label), shared) : k.label} tone={keyTone(k.id)} size={13} />
      <span>{t(`home.key.${k.id}`)}</span>
    </button>
  );
  const press = (id: string) => {
    if (id === 'dictation') return onGo('dictation'); // it types where the cursor is: its page says how
    if (id === 'snap') return onSnap();
    if (id === 'record') return onRecord();
    void api.pressShortcut(id).catch((e) => onToast(String(e)));
  };

  // ---- what stands in the way: a line each, with its one fix
  const troubles: { id: string; text: ReactNode; fix?: { label: string; run: () => void }; quiet?: boolean }[] = [];
  if (has('dictation') && dict.dl) {
    troubles.push({ id: 'download', quiet: true, text: <ModelProgress dl={dict.dl} total={dict.models?.models.find((x) => x.id === dict.dl!.id)?.size_mb} onStop={() => void api.modelDownloadCancel().catch(() => {})} /> });
  } else if (has('dictation') && noModel) {
    const rec = dict.models!.models.find((x) => x.id === dict.models!.recommended);
    troubles.push({ id: 'model', text: t('home.dictation.no_model'), fix: { label: `${t('home.dictation.download')}${rec?.size_mb ? ` · ${mb(rec.size_mb)}` : ''}`, run: () => void dict.download(dict.models!.recommended) } });
  }
  if (notAdded(off, hotkeys)) troubles.push({ id: 'unbound', text: t(unboundText(hotkeys)), fix: { label: t('home.keys.add'), run: () => void api.askShortcuts().catch((e) => onToast(String(e))) } });
  const taken = (['dictation', 'cards', 'screen_text', 'recording'] as const).filter(has)
    .flatMap((c) => (c === 'dictation' ? DICTATION_KEYS : SHOWN_KEYS[c])).filter((a) => BAD.has(hk(a)?.result ?? '')).map((a) => hk(a)!.label || a);
  if (taken.length) {
    const all = taken.slice(1).reduce((a, b) => t('home.keys.and', { a, b }), taken[0]);
    troubles.push({ id: 'keys', text: t(taken.length === 1 ? 'home.keys.taken' : 'home.keys.taken_several', { a: all }), fix: { label: t('home.keys.change'), run: () => onSettings('shortcuts') } });
  }
  if (has('screen_text') && status.platform === 'gnome' && !shotsAllowed)
    troubles.push({ id: 'shots', text: t('home.screen_text.allow'), fix: { label: t('st.screentext.allow.button'), run: () => void api.screenTextAllow().then((r) => setShotsAllowed(r.ok), () => {}) } });
  if (has('phone') && remote && phoneNeedsAttention(remote)) troubles.push({ id: 'phone', text: t('home.phone.needs_access'), fix: { label: t('home.phone.look'), run: () => onGo('phone') } });
  else if (has('phone') && remote?.service && remote.serviceOld) troubles.push({ id: 'phone', quiet: true, text: t('phone.service.old'), fix: { label: t('home.phone.look'), run: () => onGo('phone') } });

  // ---- a row's one action
  const recOf = (e: FeedEntry) => (e.kind === 'recording' ? sources.recording.get(e.key) ?? null : null);
  const recAct = (r: Recording) => {
    const a = inlineAction(r, recAgent);
    return a === 'set_up_agent' ? null : a; // (its detail has it)
  };
  const isFailed = (e: FeedEntry) => (e.kind === 'dictation' || e.kind === 'card') && e.sub === 'failed';
  /** being heard (again): nothing to do with it until its words are here */
  const busy = (e: FeedEntry) => retrying.has(e.key) || (e.kind === 'card' && e.sub === 'waiting');
  const actionOf = (e: FeedEntry): string => {
    const r = recOf(e);
    if (r) return recAct(r) ? actionLabel(recAct(r)!, r) : t('home.entry.open');
    return t(isFailed(e) ? 'home.entry.retry' : e.kind === 'item' ? 'home.entry.open' : 'home.entry.copy');
  };
  const copy = (e: FeedEntry) => {
    if (busy(e)) return;
    const c = e.kind === 'card' ? sources.card.get(e.key) : null;
    const text = e.kind === 'dictation' ? D.finalText(sources.dictation.get(e.key)!) : e.kind === 'screen_text' ? sources.text.get(e.key)!.text : e.text;
    // a card: its picture and its note, as the Cards page copies it
    const done = c?.session ? api.cardAction('copy', c.session, c.n) : api.copyText(text);
    done.then(() => {
      setCopied(feedId(e));
      setTimeout(() => setCopied((k) => (k === feedId(e) ? null : k)), 1200);
    }, (err) => onToast(String(err)));
  };
  /** A failed dictation's Retry: the recording again, the text onto the clipboard (never pasted: the user is here). */
  const retry = async (e: FeedEntry) => {
    // a card says itself how it goes (cards://changed), the island why it couldn't
    const c = e.kind === 'card' ? sources.card.get(e.key) : null;
    if (c) return void (c.session && api.cardAction('hear', c.session, c.n).catch((err) => onToast(String(err))));
    if (retrying.has(e.key)) return;
    setRetrying((w) => new Set(w).add(e.key));
    try {
      await api.dictationRetry(e.key);
      onToast(t('dictation_page.retry.done'));
      await load();
    } catch (err) {
      onToast(String(err).includes('[retry_gone]') ? t('dictation_page.retry.gone') : t('dictation_page.retry.failed'));
    } finally {
      setRetrying((w) => {
        const n = new Set(w);
        n.delete(e.key);
        return n;
      });
    }
  };
  const act = (e: FeedEntry) => {
    if (busy(e)) return;
    const r = recOf(e);
    if (r) return runRecAction(recAct(r) ?? recClick(r), r, recHandlers);
    if (isFailed(e)) return void retry(e);
    return e.kind === 'item' ? onReveal(e.key) : copy(e);
  };
  /** A double click, Enter: the recording's detail, never its Organize. */
  const open = (e: FeedEntry) => {
    const r = recOf(e);
    switch (opens(e)) {
      case 'recording': return r ? runRecAction(recClick(r), r, recHandlers) : undefined;
      case 'dictation': return onGo('dictation');
      case 'item': return onReveal(e.key);
      default: return copy(e);
    }
  };
  const entryMenu = (e: FeedEntry): MenuEntry[] => {
    const r = recOf(e);
    if (r) return recMenu(r, recAgent, recHandlers);
    const all = ALL[e.kind]!;
    return [
      { label: actionOf(e), disabled: busy(e), run: () => act(e) },
      ...(e.kind === 'item' && e.text ? [{ label: t('home.entry.copy_title'), run: () => copy(e) }] : []),
      { kind: 'separator' } as MenuEntry,
      { label: t(all.key), run: () => onGo(all.place) },
    ];
  };
  const links = closing(feed, searching).filter((k) => ALL[k]);

  // ---- the keyboard
  const rowIds = feed.entries.map((e) => `row:${feedId(e)}`);
  const at = cursor && rowIds.includes(cursor) ? cursor : null;
  const goTo = (id: string | null) => {
    if (!id) return;
    if (id.startsWith('row:')) setCursor(id);
    root.current?.querySelector<HTMLElement>(`[data-stop="${CSS.escape(id)}"]`)?.focus();
  };
  const onKey = (e: KeyboardEvent) => {
    const el = e.target as HTMLElement | null;
    if (e.defaultPrevented || e.isComposing || !(el === document.body || root.current?.contains(el))) return;
    const ctrl = e.ctrlKey || e.metaKey;
    const stop = (f: () => void) => {
      e.preventDefault();
      f();
    };
    const toField = () => {
      field.current?.focus();
      field.current?.select();
    };
    if (ctrl && !e.altKey && !e.shiftKey && e.key.toLowerCase() === 'f') return stop(toField);
    const stops = (p: string) => [...(root.current?.querySelectorAll<HTMLElement>(`[data-stop^="${p}"]`) ?? [])].map((x) => x.dataset.stop!);
    const below = [...stops('fix:'), ...stops('row:'), ...stops('link:')];
    if (el === field.current) {
      // ↓ or Enter go into the results, Esc empties the field and lets go
      if (e.key === 'ArrowDown' || e.key === 'Enter')
        return stop(() => {
          if (typed.trim() !== query.trim()) flushSync(() => setQuery(typed)); // (sooner than it would look: the results of these words)
          goTo(stops('row:')[0] ?? null);
        });
      if (e.key === 'Escape')
        return stop(() => {
          setTyped('');
          field.current?.blur();
        });
      return;
    }
    const from = el?.closest<HTMLElement>('[data-stop]')?.dataset.stop ?? at;
    const dir = ({ ArrowDown: 'down', ArrowUp: 'up', ArrowLeft: 'left', ArrowRight: 'right' } as const)[e.key as 'ArrowDown'];
    if (dir && !ctrl && !e.altKey) return stop(() => goTo(walk(stops('key:'), below, from, dir)));
    const row = from?.startsWith('row:') ? feed.entries.find((x) => `row:${feedId(x)}` === from) : undefined;
    if (row && el?.dataset.stop === from && !ctrl && (e.key === 'Enter' || e.key === ' ')) return stop(() => open(row));
    if (row && ctrl && e.key.toLowerCase() === 'c' && !window.getSelection()?.toString() && row.kind !== 'recording' && !isFailed(row)) return stop(() => copy(row));
    if (e.key === 'Escape') {
      if (at) return stop(() => {
        setCursor(null);
        (document.activeElement as HTMLElement | null)?.blur();
      });
      if (typed) return stop(() => setTyped(''));
      return;
    }
    if (ctrl || e.altKey) return;
    if (e.key === '/') return stop(toField);
    // a letter or a digit starts a search with it (the key itself lands in the field)
    if (e.key.length === 1 && /[\p{L}\p{N}]/u.test(e.key)) toField();
  };
  const keyRef = useRef(onKey);
  keyRef.current = onKey;
  useEffect(() => {
    const h = (e: KeyboardEvent) => keyRef.current(e);
    window.addEventListener('keydown', h, true);
    return () => window.removeEventListener('keydown', h, true);
  }, []);
  // a new search starts from the top
  useEffect(() => setCursor(null), [query]);

  const mark = (s: string) => (searching ? D.marked(s, terms).map(([x, on], i) => (on ? <mark key={i}>{x}</mark> : x)) : s);
  const hold = cfg?.record?.dictation?.mode === 'hold';

  return (
    <div className="pg" data-testid="home">
      <div className="pg-col hm-col" ref={root}>
        <h1 className="hm-title">{t('home.title')}</h1>
        <div className="hm-search">
          <Icon name="search" size={16} />
          <input ref={field} type="search" value={typed} placeholder={t('home.search')} aria-label={t('home.search')} spellCheck={false}
            onChange={(e) => setTyped(e.target.value)} data-testid="home-search" />
          {!typed && <Keys label="Ctrl+F" size={10} />}
        </div>

        {!searching && keys.length > 0 && (
          <div className={`hm-keys${shared ? ' one' : ''}`}>
            {shared ? (
              <>
                {keys.filter((k) => k.id === 'dictation').map(keycap)}
                {/* what the rest start with, once, and all of them on one plate with it: it is held for each, not for the first */}
                <div className="hm-chord">
                  <span className="hm-mods" aria-hidden><Keys label={shared} size={13} />+</span>
                  {keys.filter((k) => k.id !== 'dictation').map(keycap)}
                </div>
              </>
            ) : keys.map(keycap)}
          </div>
        )}

        {!searching && troubles.length > 0 && (
          <div className="hm-troubles">
            {troubles.map((x) => (
              <div key={x.id} className={`hm-trouble${x.quiet ? ' quiet' : ''}`} data-testid={`home-trouble-${x.id}`}>
                <span>{x.text}</span>
                {x.fix && <button type="button" className="pg-link" data-stop={`fix:${x.id}`} onClick={x.fix.run}>{x.fix.label}</button>}
              </div>
            ))}
          </div>
        )}

        {!loaded ? null : feed.entries.length === 0 ? (
          <div className="hm-empty" data-testid="home-empty">
            {searching ? items.q === wanted && <p className="hm-empty-none">{t('home.search.none')}</p>
              : !on.length ? <p className="hm-empty-title quiet">{t('home.empty.all_off')}</p>
              : has('dictation') && dictKey && !noModel ? <p className="hm-empty-title">{t(hold ? 'home.empty.press_hold' : 'home.empty.press', { a: keyInText(dictKey, i18n().lang).trimEnd() })}</p>
              : <p className="hm-empty-title quiet">{t('home.empty.title')}</p>}
            {!searching && has('dictation') && has('cards') && <p className="hm-empty-line">{t('home.empty.detail')}</p>}
          </div>
        ) : (
          <div className="hm-recent" data-testid="home-recent">
            {feedDays(feed.entries).map((d) => (
              <section key={d.day}>
                <h2 className="hm-day">{dayLabel(d.day)}</h2>
                {d.rows.map((e) => {
                  const id = `row:${feedId(e)}`;
                  const rec = recOf(e);
                  const card = e.kind === 'card' ? sources.card.get(e.key) : null;
                  const item = e.kind === 'item' ? sources.item.get(e.key) : null;
                  const de = e.kind === 'dictation' ? sources.dictation.get(e.key) : null;
                  const failed = isFailed(e);
                  const snippet = searching && item?.snippet && !found(query, e.text) ? item.snippet : null;
                  return (
                    <div key={id} role="button" className={`hm-row${at === id ? ' sel' : ''}${copied === feedId(e) ? ' copied' : ''}`} data-stop={id} tabIndex={(at ?? rowIds[0]) === id ? 0 : -1}
                      data-testid={rec ? `home-entry-recording-${rec.state.kind}` : failed ? `home-entry-${e.kind}-failed` : `home-entry-${e.kind}`}
                      title={(rec && recTip(rec, recAgent)) || (failed && e.kind === 'dictation' ? t('dictation_page.retry.tip') : undefined)} aria-busy={retrying.has(e.key) || undefined}
                      onClick={() => setCursor(id)} onDoubleClick={() => open(e)}
                      onContextMenu={(ev) => {
                        ev.preventDefault();
                        setCursor(id);
                        menu.open(entryMenu(e), { x: ev.clientX, y: ev.clientY });
                      }}>
                      <span className="hm-row-text">
                        <span className={`hm-row-title${failed ? ' attn' : e.text && e.sub !== 'waiting' ? '' : ' none'}`}>{failed && retrying.has(e.key) ? t('home.entry.retrying') : e.text ? mark(e.text) : t('cards.no_note')}</span>
                        <span className="hm-row-sub">
                          {de && <AppTile name={D.appName(de) ?? '?'} exe={exeOf(de)} size={16} />}
                          {item && <KindIcon kind={item.kind} size={14} />}
                          <span className={rec?.state.kind === 'failed' ? 'attn' : undefined}>{e.source}</span>
                          {snippet && <span className="hm-row-match">{mark(snippet.replace(/[[\]]/g, ''))}</span>}
                        </span>
                      </span>
                      {card?.src && <img className="hm-pic" src={card.src} alt="" draggable={false} />}
                      <span className="hm-row-end">
                        <time>{clock(e.time)}</time>
                        <button type="button" tabIndex={-1} className="hm-act" disabled={busy(e)} aria-label={copied === feedId(e) ? t('dictation_page.copied') : actionOf(e)}
                          onClick={(ev) => {
                            ev.stopPropagation();
                            setCursor(id);
                            act(e);
                          }} onDoubleClick={(ev) => ev.stopPropagation()}>
                          <span>{actionOf(e)}</span>
                          {copied === feedId(e) && <Icon name="check" size={14} />}
                        </button>
                      </span>
                    </div>
                  );
                })}
              </section>
            ))}
            {links.length > 0 && (
              <div className="hm-all">
                {links.map((k) => (
                  <button key={k} className="pg-link" data-stop={`link:${k}`} onClick={() => onGo(ALL[k]!.place, searching ? query.trim() : undefined)}>{t(ALL[k]!.key)}</button>
                ))}
              </div>
            )}
          </div>
        )}
      </div>
      {menu.node}
    </div>
  );
}

/** Dictation's own shortcuts besides its key (Edit by voice, Reformat the last dictation): said when one is taken too. */
const DICTATION_KEYS = ['edit', 'reformat'];

/** Each kind's own page (a recording has none: its link is the items', home.ts `closing`). */
const ALL: Partial<Record<FeedKind, { key: string; place: Place }>> = {
  dictation: { key: 'home.all.dictation', place: 'dictation' },
  card: { key: 'home.all.cards', place: 'cards' },
  screen_text: { key: 'home.all.screen_text', place: 'screen_text' },
  item: { key: 'home.all.items', place: 'all' },
};
