// The top of a feature's page (Dictation, Cards, Text & Translation, Remote Control): its name, then its tabs (the
// catalog's TABS; the last is the feature's own options), a quiet line under them, the page's actions at the end. The
// same place on every tab, so the tabs never move under the pointer. One stop for Tab; ← → go between them.
import { useEffect, useLayoutEffect, useRef, type ReactNode } from 'react';
import { t } from '../i18n';
import { TABS, type FeaturePage } from '../settings/catalog';
import './pages.css';

/** the focus was on this page's tab when its head went away: a tab brings another component, with a head of its own,
 *  and that one takes the focus back */
let held: { page: FeaturePage; at: number } | null = null;

export function PageHead({ page, tab, onTab, sub, children }: {
  page: FeaturePage;
  tab: string;
  onTab: (tab: string) => void;
  sub?: ReactNode;
  /** the page's own actions, at the trailing edge */
  children?: ReactNode;
}) {
  const on = useRef<HTMLButtonElement>(null);
  useLayoutEffect(() => {
    const list = on.current?.parentElement;
    return () => {
      if (list?.contains(document.activeElement)) held = { page, at: Date.now() };
    };
  }, [page, tab]);
  useEffect(() => {
    if (held?.page === page && Date.now() - held.at < 1000) on.current?.focus({ preventScroll: true });
    held = null;
  }, [page, tab]);
  const tabs = TABS[page];
  const title = t(`feature.${page}`);
  return (
    <header className="pg-head">
      <div className="pg-head-row">
        <h1 className="pg-title">{title}</h1>
        <div className="seg" role="tablist" aria-label={title}
          onKeyDown={(e) => {
            const i = tabs.findIndex((x) => x.id === tab);
            const to = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: tabs.length - 1 }[e.key];
            if (to === undefined) return;
            e.preventDefault();
            e.stopPropagation();
            onTab(tabs[(to + tabs.length) % tabs.length].id);
          }}>
          {tabs.map((x) => (
            <button key={x.id} ref={x.id === tab ? on : undefined} type="button" role="tab" aria-selected={x.id === tab} tabIndex={x.id === tab ? 0 : -1}
              className={x.id === tab ? 'on' : ''} data-testid={`${page}-tab-${x.id}`} onClick={() => onTab(x.id)}>
              {t(x.title)}
            </button>
          ))}
        </div>
        {children && <div className="pg-head-acts">{children}</div>}
      </div>
      {sub && <div className="pg-sub">{sub}</div>}
    </header>
  );
}
