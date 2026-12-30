// Asked once when the window opens (the Mac's CloudSpeechAsk): nothing on this computer can recognise a dictation and nothing was
// chosen, but a connected cloud service can. Until 1.5.2 automatic used it without a word; now a recording goes to a company
// only after a yes. A no leaves dictation without a model, as Settings → Models & API says.
import { useEffect, useState } from 'react';
import { api } from '../api';
import { cloudAskFor, markAsked } from '../settings/cloudPresets';
import { S } from '../settings/kit';
import { Confirm } from '../settings/PhonePane';
import { presetName } from './DictationSettings';

/** Remember that this service was asked about (record.dictation.cloud_asked): never twice. */
export async function rememberAsked(id: string): Promise<void> {
  const s = await api.settings();
  await api.setSettings({ record: { dictation: markAsked(s.config?.record?.dictation, id) } });
}

export function CloudSpeechAsk({ onToast }: { onToast: (m: string) => void }) {
  const [ask, setAsk] = useState<{ id: string; preset: string; jobs: string[] } | null>(null);
  useEffect(() => {
    let on = true;
    Promise.all([api.dictationModels(), api.settings()]).then(([m, s]) => on && setAsk(cloudAskFor(m, s.config?.record?.dictation)), () => {});
    return () => { on = false; };
  }, []);
  if (!ask) return null;
  const answer = async (use: boolean) => {
    setAsk(null);
    try {
      await rememberAsked(ask.id);
      if (use) await api.cloudAskUse(ask.id, ask.jobs);
    } catch (e) {
      onToast(String(e));
    }
  };
  const name = presetName(ask.preset);
  return (
    <Confirm danger={false} title={S(ask.jobs.includes('dictation') ? 'models.speech.none.title' : 'models.speech.rest.title', name)} detail={S('models.speech.none.message', name)}
      cancel={S('models.speech.ask.later')} ok={S('models.speech.none.use')} onClose={() => answer(false)} onOk={() => answer(true)} />
  );
}
