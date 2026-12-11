// Settings → Dictation → Style by app (the Mac's DictationAppStyles.swift): the apps the user dictates into, from the
// history and most used first, and the ones with a style of their own, each with a pop-up; the rest behind "More apps",
// any other through Add App…. Which apps, in what order, and what a choice stores: ../appstyles.ts. A dictation's detail
// has the same setting (`AppStylePopup`, DictationView.tsx).
import { useCallback, useEffect, useState } from 'react';
import { Icon } from '@blurt/icons';
import { api } from '../api';
import { effective, inherited, ownStyles, rows, setApp, STYLES, stem, type StyleId, type Styles, type UsedApp } from '../appstyles';
import { appName } from '../dictation';
import { Group, Popup, S } from '../settings/kit';
import { AppTile } from './DictationView';
import './dictation-extras.css';

const FOLLOW = '';
const styleName = (s: StyleId) => S(`dictation.style.${s}`);

/** An app's style: the default, named by the style it stands for, then the four styles. `d`: record.dictation. */
export function AppStylePopup({ app, d, label, set }: {
  app: UsedApp;
  d: Record<string, any>;
  label: string;
  set: (patch: { styles: Styles | undefined; polish: 'off' | undefined }) => void;
}) {
  const stored = { styles: d.styles ?? {}, polish: d.polish === 'off' ? ('off' as const) : undefined };
  const now = effective(stored);
  return (
    <Popup label={label} value={ownStyles(now)[app.app] ?? FOLLOW} dividers={[1]}
      choices={[[FOLLOW, S('dictation.style.follow', styleName(inherited(app, now)))], ...STYLES.map((s) => [s, styleName(s)] as [string, string])]}
      onChange={(v) => {
        const r = setApp((v || null) as StyleId | null, app.app, stored);
        set({ styles: Object.keys(r.styles).length ? r.styles : undefined, polish: r.polish });
      }} />
  );
}

/** What kind of app each is, for the ones dictated into and `more`. */
export function useApps(more: string[]): UsedApp[] | null {
  const [apps, setApps] = useState<UsedApp[] | null>(null);
  const key = more.join('\n');
  useEffect(() => {
    let live = true;
    api.dictationApps(more).then((a) => live && setApps(a), () => live && setApps([]));
    return () => void (live = false);
  }, [key]);
  return apps;
}

export const usedAppName = (a: UsedApp) => appName({ app: a.app, app_name: a.name }) ?? a.app;

export function AppStyles({ d, set, off }: { d: Record<string, any>; set: (patch: Record<string, unknown>) => void; off: boolean }) {
  const stored = { styles: (d.styles ?? {}) as Styles, polish: d.polish === 'off' ? ('off' as const) : undefined };
  const now = effective(stored);
  const [more, setMore] = useState(false);
  // this visit's: apps whose style was changed (their rows stay), apps picked with Add App… (their full paths)
  const [kept, setKept] = useState<string[]>([]);
  const [added, setAdded] = useState<string[]>([]);
  // the order is made once a visit: nothing moves under the pointer
  const [first] = useState(() => Object.keys(ownStyles(now)));
  const apps = useApps([...first, ...added]);
  const add = useCallback(async () => {
    const p = await api.dictationAppPick().catch(() => null);
    if (p) setAdded((a) => (a.some((x) => stem(x) === stem(p)) ? a : [...a, p]));
  }, []);
  if (!apps) return null;
  const list = rows(apps.filter((a) => a.takes > 0).map((a) => a.app), now, kept, added.map(stem));
  const learned = new Set(((now.learned ?? []) as string[]).map(stem));
  const row = (id: string) => {
    const a = apps.find((x) => x.app === id);
    if (!a) return null;
    const name = usedAppName(a);
    return (
      <div key={id} className="st-row da-app" data-testid="app-style" data-app={id}>
        <AppTile name={name} exe={a.exe_path ?? a.app} size={18} />
        <div className="st-text">
          <div className="st-row-title">
            <span className="da-name">{name}</span>
            {learned.has(id) && <span className="st-badge">{S('dictation.style.learned')}</span>}
          </div>
        </div>
        <div className="st-ctl">
          <AppStylePopup app={a} d={d} label={name} set={(p) => {
            setKept((k) => [...new Set([...k, id])]);
            set(p);
          }} />
        </div>
      </div>
    );
  };
  return (
    <Group id="dictation.apps" accessory={<button className="st-small" disabled={off} onClick={add}>{S('dictation.style.apps.add')}</button>}>
      <div className={`st-set ${off ? 'off' : ''}`} inert={off}>
        {!list.shown.length && <p className="da-none">{S('dictation.style.apps.none')}</p>}
        {list.shown.map(row)}
        {list.more.length > 0 && (
          <button type="button" className="da-more" aria-expanded={more} onClick={() => setMore((x) => !x)}>
            <Icon name="chevron-right" size={12} className={`st-chev ${more ? 'open' : ''}`} />
            {S('dictation.style.apps.more', list.more.length)}
          </button>
        )}
        {more && list.more.map(row)}
      </div>
    </Group>
  );
}
