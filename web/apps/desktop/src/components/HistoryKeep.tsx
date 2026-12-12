// How long a history is kept, said over the history itself (the Mac's MainWindow/HistoryKeep.swift): a quiet menu at the
// end of the line over the list, its last item clears it. Text & Translation's (record.screen_text.history_days: 7, 30 —
// the default, no key —, -1 forever, 0 not kept; screen_text/history.rs prunes to it when the list is read). A shorter
// period, or Don't keep, that would delete entries asks first ("Delete 12 entries?", 2026-11-21); so does Clear History….
// Dictation's is DictationView.tsx's own, the same look.
import { useState } from 'react';
import { Icon } from '@blurt/icons';
import { api, type ScreenTextHistory } from '../api';
import { wouldDelete } from '../screentext';
import { S } from '../settings/kit';
import { Menu, MenuItem } from './DictMenu';

const period = (d: number) => (d === 0 ? S('dictation.history.dont_keep') : d < 0 ? S('settings.screen_text.history.forever') : S('dictation.history.days', d));
const state = (d: number) => (d === 0 ? S('dictation.history.summary.off') : d < 0 ? S('dictation.history.kept_forever') : S('dictation.history.kept', S('dictation.history.days', d)));

export function ScreenTextKeep({ data, reload, onToast }: { data: ScreenTextHistory; reload: () => Promise<unknown>; onToast: (m: string) => void }) {
  const [menu, setMenu] = useState<{ x: number; y: number; right: true } | null>(null);
  /** the question showing: a shorter period, or clearing */
  const [ask, setAsk] = useState<{ days: number | null; n: number } | null>(null);
  const apply = async (days: number | null) => {
    setAsk(null);
    try {
      if (days === null) await api.screenTextHistoryClear();
      else {
        const { history_days: _, ...rest } = (await api.settings()).config?.record?.screen_text ?? {};
        await api.setSettings({ record: { screen_text: { ...rest, ...(days === 30 ? {} : { history_days: days }) } } });
      }
    } catch (e) {
      onToast(String(e));
    }
    await reload();
  };
  const pick = (days: number) => {
    if (days === data.days) return;
    const n = wouldDelete(data.entries, days, Date.now() / 1000);
    if (n) setAsk({ days, n });
    else void apply(days);
  };
  const label = S('settings.screen_text.history.keep');
  return (
    <>
      <button className="dict-keep" aria-haspopup="menu" aria-expanded={!!menu} title={label} aria-label={`${label}: ${state(data.days)}`}
        data-setting="screentext.history_keep" data-testid="screen-text-keep"
        onClick={(ev) => { const b = ev.currentTarget.getBoundingClientRect(); setMenu({ x: b.right, y: b.bottom + 4, right: true }); }}>
        {state(data.days)}
        <Icon name="chevron-down" size={12} />
      </button>
      {menu && (
        <Menu at={menu} onClose={() => setMenu(null)}>
          <div className="dict-mhead">{label}</div>
          {[...new Set([7, 30, ...(data.days > 0 ? [data.days] : []), -1, 0])].map((d) => (
            <MenuItem key={d} label={period(d)} checked={data.days === d} onClick={() => pick(d)} />
          ))}
          {data.count > 0 && (
            <>
              <div className="dict-sep" />
              <MenuItem label={S('settings.screen_text.history.clear')} danger testId="screen-text-clear" onClick={() => setAsk({ days: null, n: data.count })} />
            </>
          )}
        </Menu>
      )}
      {ask && (
        <div className="overlay" onClick={() => setAsk(null)}>
          <div className="sheet dict-confirm" role="alertdialog" aria-modal="true" onClick={(e) => e.stopPropagation()}
            onKeyDown={(e) => e.key === 'Escape' && setAsk(null)}>
            <h3>{ask.days === null ? S('settings.screen_text.history.clear.title') : S('settings.screen_text.history.shorten.title', ask.n)}</h3>
            <p>{ask.days === null ? S('settings.screen_text.history.clear.message', ask.n)
              : ask.days === 0 ? S('settings.screen_text.history.shorten.off', ask.n)
                : S('settings.screen_text.history.shorten.message', S('dictation.history.days', ask.days))}</p>
            <div className="dict-confirm-foot">
              <button autoFocus className="dict-confirm-cancel" onClick={() => setAsk(null)}>{S('settings.screen_text.history.cancel')}</button>
              <button className="dict-danger-tint" onClick={() => void apply(ask.days)}>
                {S(ask.days === null ? 'settings.screen_text.history.clear.confirm' : 'settings.screen_text.history.shorten.confirm')}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
