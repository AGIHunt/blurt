// Asked once when the window opens (the Mac's CloudSpeechAsk): nothing on this computer can recognise a dictation and nothing was
// chosen, but a connected cloud service can. Until 1.5.2 automatic used it without a word; now a recording goes to a company
// only after a yes. A no leaves dictation without a model, as Settings → Models & API says.
import { useEffect, useRef, useState } from 'react';
import { api } from '../api';
import { cloudAskFor, markAsked, type CloudAsk } from '../settings/cloudPresets';
import { S } from '../settings/kit';
import { Confirm } from '../settings/PhonePane';
import { presetName } from './DictationSettings';

/** Remember that this service was asked about (record.dictation.cloud_asked): never twice. */
export async function rememberAsked(id: string): Promise<void> {
  const s = await api.settings();
  await api.setSettings({ record: { dictation: markAsked(s.config?.record?.dictation, id) } });
  window.dispatchEvent(new Event(CHANGED));
}
/** record.dictation was changed here: a page that saves it whole reads it again, or it would undo the answer. */
const CHANGED = 'blurt-dictation-changed';
export function useDictationChanged(reload: () => void) {
  const now = useRef(reload);
  now.current = reload;
  useEffect(() => {
    const f = () => now.current();
    window.addEventListener(CHANGED, f);
    return () => window.removeEventListener(CHANGED, f);
  }, []);
}

/** Settings just added a service: the question again, when this computer has no model for the job (true: it is asked here). */
export async function askAboutCloud(): Promise<boolean> {
  const ask = await read().catch(() => null);
  if (ask) window.dispatchEvent(new CustomEvent(ASK, { detail: ask }));
  return !!ask;
}
const ASK = 'blurt-cloud-ask';
const read = async (): Promise<CloudAsk | null> => {
  const [m, s, c] = await Promise.all([api.dictationModels(), api.settings(), api.cloudSummary()]);
  return cloudAskFor(m, s.config?.record?.dictation, c.services);
};

export function CloudSpeechAsk({ onToast }: { onToast: (m: string) => void }) {
  const [ask, setAsk] = useState<CloudAsk | null>(null);
  useEffect(() => {
    let on = true;
    read().then((a) => on && setAsk(a), () => {});
    const again = (e: Event) => setAsk((e as CustomEvent<CloudAsk>).detail);
    window.addEventListener(ASK, again);
    return () => { on = false; window.removeEventListener(ASK, again); };
  }, []);
  if (!ask) return null;
  const answer = async (use: boolean) => {
    setAsk(null);
    try {
      await rememberAsked(ask.id);
      if (use) {
        await api.cloudAskUse(ask.id, ask.jobs);
        window.dispatchEvent(new Event(CHANGED));
      }
    } catch (e) {
      onToast(String(e));
    }
  };
  const name = ask.name ?? presetName(ask.preset ?? 'openai');
  return (
    <Confirm danger={false} title={S(ask.jobs.includes('dictation') ? 'models.speech.none.title' : 'models.speech.rest.title', name)} detail={S(ask.local ? 'models.speech.ask.message' : 'models.speech.none.message', name)}
      cancel={S('models.speech.ask.later')} ok={S('models.speech.none.use')} onClose={() => answer(false)} onOk={() => answer(true)} />
  );
}
