// A feature's own settings, the last tab of its page (2026-12-11; before, a pane of Settings): the pane under the page's
// head, with the rows, the words and the search entries it always had (catalog.ts PANES `page`).
import type { AppStatus } from '../api';
import type { FeaturePage } from '../settings/catalog';
import { PageHeadContext } from '../settings/kit';
import { openSettings } from '../settings/open';
import { PhonePane } from '../settings/PhonePane';
import { DictationPane, ScreenTextPane } from './DictationSettings';
import { PageHead } from './PageHead';
import { CardsPane, useSettings } from './SettingsView';

export function FeatureOptions({ page, status: given, onTab, onToast }: {
  page: FeaturePage;
  status: AppStatus;
  onTab: (tab: string) => void;
  onToast: (m: string) => void;
}) {
  const { s, status, save, keyOf, win, portalKey } = useSettings(given, onToast);
  const cfg = s?.config ?? {};
  const head = <PageHead page={page} tab="options" onTab={onTab} />;
  return (
    <PageHeadContext value={head}>
      {page === 'phone' ? (
        <PhonePane />
      ) : !s ? (
        // the head is there from the first frame: the tabs don't blink while the settings are read
        <div className="st-page"><div className="st-col">{head}</div></div>
      ) : page === 'dictation' ? (
        <DictationPane cfg={cfg} save={save} goModels={() => openSettings('speech/speech.dictation')} goTranslate={() => openSettings('speech/speech.translate')} keyOf={keyOf} portalKey={portalKey} escKey={status.esc} escOffered={status.esc_offered !== false} />
      ) : page === 'cards' ? (
        <CardsPane cfg={cfg} save={save} win={win} />
      ) : (
        <ScreenTextPane cfg={cfg} save={save} goModels={(row) => openSettings(`speech/${row}`)} linux={status.platform === 'gnome'} />
      )}
    </PageHeadContext>
  );
}
