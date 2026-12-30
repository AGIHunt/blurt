// Dictation → Options, Text & Translation → Options and Settings → Models on Windows (the Mac's
// Settings/DictationPane.swift, ScreenTextPane.swift, SpeechPane.swift + CloudServicesPane.swift), on the panes' one
// grid (../settings/kit.tsx):
//   Dictation       the key, how it starts and stops, the sounds · the style, per app (AppStyles.tsx), saved info
//                   (SavedInfo.tsx) · what
//                   double-tap Ctrl translates into and the model that translates · the recordings and the models
//                   dictation runs on (chosen in Models); how long the history is kept is over the history itself
//   Text & Trans…   what Alt+Shift+T translates into (its own target, not dictation's; under Auto, where other
//                   languages go) and the model that translates; how long the history keeps what was read and Clear
//                   History…
//   Models          the recommended download while it is missing · the cloud models you connected (the key in
//                   Windows Credential Manager, never in a file; Add… and each one's Edit… are sheets) · the model
//                   each job uses · every speech model on this PC
// What the Mac has here that Windows doesn't (yet): docs/design/windows-parity/settings.md.
import { useEffect, useRef, useState } from 'react';
import { api, builds, listen, type AgentSetupState, type AgentSetupStep, type AppStatus, type AsrModel, type CloudSummary, type CuratedOption, type DictationHistory, type VoiceprintEvent, type VoiceprintStatus } from '../api';
import { t } from '../i18n';
import { Icon } from '@blurt/icons';
import { Group, lang, Line, Page, Popup, Row, S, Switch, TextLink, Toggle, useAsked } from '../settings/kit';
import { Confirm } from '../settings/PhonePane';
import { mb, ModelProgress, roomLine, useDictationModels } from './ModelDownload';
import { openSettings } from '../settings/open';
import { Menu, type MenuAt, type MenuEntry } from './Menu';
import { CATEGORIES, choose, defaultStyle, STYLES, type StyleId } from '../appstyles';
import { cancelKeyName, dictationKeyInline } from '../dictkey';
import { AppStyles } from './AppStyles';
import { CancelKeyRow, DictationKeyRow, PortalCancelRow, PortalKeyRow } from './DictationKeys';
import { SavedInfo } from './SavedInfo';
import { askAboutCloud, rememberAsked } from './CloudSpeechAsk';
import { addSheetServices, cloudRecogniser, CURATED, detectKey, editStart, endpointOf, hearing, hears, hostOf, isCustom, isRegional, isSpeechRow, knownSpeech, listIn, offersDictation, onThisComputer, readsInCloud, RECOGNISER,
  regionAddress, serviceModel, sheetJobs, SPEECH_PRESETS, speechModels, systemRegion, takesUp, textPreset, usesOf, withReading, type Endpoint, type JobRow, type Region, type TextJob, type TextPreset } from '../settings/cloudPresets';

type Save = (patch: Record<string, unknown>) => Promise<void>;

/** The translate targets (the Mac's DictationTranslateTarget), each by its own name. */
const TARGETS: [string, string][] = [
  ['en', 'English'], ['zh', '简体中文'], ['zh-Hant', '繁體中文'], ['ja', '日本語'], ['ko', '한국어'], ['fr', 'Français'],
  ['de', 'Deutsch'], ['es', 'Español'], ['pt', 'Português'], ['it', 'Italiano'], ['ru', 'Русский'],
];
const endonym = (code: string) => TARGETS.find(([k]) => k === code)?.[1] ?? code;
/** Auto: the user's own language ↔ the other one (screen_text/direction.rs `Pair::of`, the Mac's TranslateAutoPair:
 *  Blurt's language when picked, else the system's; the other is English, or for an English user their next system
 *  language, or none). Read again when Blurt's language changes. */
export type AutoPair = { home: string; other: string | null };
function useAutoPair(lang: unknown): AutoPair {
  const [p, setP] = useState<AutoPair>({ home: 'en', other: null });
  useEffect(() => {
    api.translateAutoPair().then(setP, () => {});
  }, [String(lang ?? '')]);
  return p;
}
/** "Auto: 简体中文 ↔ English" / "Auto: into English" (the Mac's auto_one: a key ending in _one reads as a plural form here), then every language by its own name. */
const targetChoices = (p: AutoPair): [string, string][] => [
  ['auto', p.other ? S('dictation.translate.target.auto', endonym(p.home), endonym(p.other)) : S('dictation.translate.target.auto_into', endonym(p.home))],
  ...TARGETS,
];
/** The row's line under Auto: without a pair, how to translate text in your own language; with one (Alt+Shift+T's
 *  row only), where other languages go. */
const autoNote = (target: string, p: AutoPair) => (target === 'auto' && !p.other ? S('dictation.translate.target.auto_one.note', endonym(p.home)) : undefined);
const autoOthers = (target: string, p: AutoPair) => (target === 'auto' && p.other ? S('dictation.translate.target.auto_others', endonym(p.home)) : undefined);
/** what an older Windows build wrote ("zh-Hans") in the Mac's words */
const normTarget = (v: unknown) => (v === 'zh-Hans' ? 'zh' : typeof v === 'string' && [...TARGETS.map(([k]) => k), 'auto'].includes(v) ? v : 'auto');

type Route = { service: string; model: string };
/** A cloud model by the name Settings shows ("DeepSeek V4.1 Flash"), never its API id ("deepseek-flash") — the Mac's
 *  CuratedModels.option(job, on: service, model:).name: the job's own entry on that service first, then the same
 *  model listed for another job or service; only a model Blurt never measured keeps its id (the Mac's Custom Model). */
export function modelName(sum: CloudSummary | null, curated: Record<string, CuratedOption[]> | undefined, job: string, r: Route): string {
  const preset = sum?.services.find((s) => s.id === r.service)?.preset;
  const all = Object.entries(curated ?? {}).flatMap(([j, os]) => os.map((o) => ({ j, o })));
  const hit = all.find((x) => x.j === job && x.o.model === r.model && (!preset || x.o.service === preset))
    ?? all.find((x) => x.o.model === r.model && (!preset || x.o.service === preset))
    ?? all.find((x) => x.o.model === r.model);
  return hit?.o.name ?? r.model;
}
/** what a text job runs on (translate follows polish until it has its own route) */
const routeOf = (sum: CloudSummary | null, job: string): Route | null => sum?.routes?.[job] ?? (job === 'translate' ? sum?.routes?.polish ?? null : null);

/** "DeepSeek V4.1 Flash · cloud" / "Not set" for a text job (the Mac's CloudText.uses). */
function uses(sum: CloudSummary | null, job: 'polish' | 'translate', curated?: Record<string, CuratedOption[]>): string {
  const r = routeOf(sum, job);
  const here = onThisComputer(sum?.services.find((x) => x.id === r?.service)?.base_url ?? '');
  return r ? S(here ? 'models.uses.local' : 'models.uses.cloud', modelName(sum, curated, job, r)) : S('models.uses.none');
}
export function useCurated() {
  const [c, setC] = useState<Record<string, CuratedOption[]>>({});
  useEffect(() => {
    api.cloudCurated().then((x) => setC(x.jobs ?? {}), () => {});
  }, []);
  return c;
}
export function useCloud() {
  const [sum, setSum] = useState<CloudSummary | null>(null);
  useEffect(() => {
    api.cloudSummary().then(setSum, () => setSum({ services: [], routes: {} }));
  }, []);
  return [sum, setSum] as const;
}

// ------------------------------------------------------------------ Dictation

export function DictationPane({ cfg, save, goModels, goTranslate, keyOf, portalKey = null, escKey = null, escOffered = true }: {
  cfg: Record<string, any>;
  save: Save;
  goModels: () => void;
  goTranslate: () => void;
  /** a capture action's key as the Shortcuts page shows it ("Alt+Shift+V"); "" when it is off */
  keyOf?: (action: string) => string;
  /** Linux without /dev/input: the one GNOME shortcut that dictates ("" before it is bound); null: right / either Alt */
  portalKey?: string | null;
  /** …and the key that cancels there; null: GNOME has none for it */
  escKey?: string | null;
  escOffered?: boolean;
}) {
  const d = cfg.record?.dictation ?? {};
  const pair = useAutoPair(cfg.lang);
  const set = (patch: Record<string, unknown>) => save({ record: { dictation: { ...d, ...patch } } });
  // record.dictation.* as dictation/prefs.rs reads it (the Mac's keys; the engine reloads them when the file changes)
  const portal = portalKey !== null;
  // the key as a sentence names it ("the right Alt key", or GNOME's "Menu"); "": GNOME has none, and no line names it
  const keyInline = portal ? portalKey && S('dictation.key.portal.inline', portalKey) : dictationKeyInline(d);
  const mode: string = ['auto', 'tap', 'hold'].includes(d.mode) ? d.mode : 'auto';
  const styles: Record<string, any> = d.styles ?? {};
  const style = d.polish === 'off' ? 'verbatim' : defaultStyle(styles);
  const tap: string = d.modifier_tap === 'single' ? 'single' : 'double';
  const [sum] = useCloud();
  const curated = useCurated();
  const { models, dl } = useDictationModels();
  const [hist, setHist] = useState<DictationHistory | null>(null);
  const [mics, setMics] = useState<{ default: string | null; devices: string[] } | null>(null);
  const [byKind, setByKind] = useState(false);
  // a search hit or a link to one of the rows under Style by App unfolds it
  useAsked((id) => /^dictation\.(cat\..+|suggest_lists|learn_styles|polish_timeout)$/.test(id) && setByKind(true));
  const loadHist = () => api.dictationHistory().then(setHist, () => {});
  useEffect(() => {
    loadHist();
    api.dictationMics().then(setMics, () => {});
  }, []);
  const days: number = d.retention_days ?? hist?.retention_days ?? 30;
  const sel = models?.models.find((m) => m.id === models.selected);
  // the polish model beside the recogniser while a style polishes ("Fun-ASR-Nano (CPU) · DeepSeek V4.1 Flash (cloud)",
  // the Mac's modelNames); Windows polishes in the cloud only
  const polishRoute = style !== 'verbatim' ? routeOf(sum, 'polish') : null;
  const modelLine = !models
    ? undefined
    : dl
      ? S('speech.rec.downloading', models.models.find((m) => m.id === dl.id)?.name ?? '')
      : sel?.installed
        ? [sel.name, polishRoute && S('dictation.models.cloud', modelName(sum, curated, 'polish', polishRoute))].filter(Boolean).join(' · ')
        : S('dictation.models.missing', models.models.find((m) => m.id === models.recommended)?.name ?? '');
  const styleName = (s: string) => S(`dictation.style.${s}`);
  const setStyle = (s: StyleId) => set(choose(s, styles));
  const byKindSummary = CATEGORIES.filter((c) => styles[c]).map((c) => S('dictation.style.by_app.pair', S(`dictation.style.cat.${c}`), styleName(styles[c]))).join(' · ')
    || S('dictation.style.by_app.detail');
  // Polish time limit (record.dictation.polish_timeout_ms): Windows' base is 4 s (engine.rs), the Mac's 3 s
  const timeout: number = typeof d.polish_timeout_ms === 'number' ? Math.min(60, Math.max(1, Math.round(d.polish_timeout_ms / 500) / 2)) : 4;
  // the reformat key (record.hotkeys.reformat, Alt+Shift+L by default) as the row says it
  const hk = cfg.record?.hotkeys?.reformat;
  const reformatKey = portal ? keyOf?.('reformat') ?? '' : hk === 'off' ? '' : typeof hk === 'string' && hk ? hk.split('+').map((p: string) => ({ opt: 'Alt', alt: 'Alt', shift: 'Shift', ctrl: 'Ctrl', cmd: 'Ctrl' })[p.toLowerCase()] ?? p.toUpperCase()).join('+') : 'Alt+Shift+L';
  const setTimeoutS = (x: number) => set({ polish_timeout_ms: x === 4 ? undefined : Math.round(x * 1000) });
  const on = d.enabled !== false;
  // Start and stop's ⓘ (the Mac's dictation.mode.help): the key that cancels, and the voice note's key for keeping speech
  const voiceKey = keyOf?.('voice') || S('dictation.settings.voice_note_off');
  const cancels = portal ? escKey : cancelKeyName(d);
  const modeHelp = cancels ? S('dictation.mode.help', cancels, voiceKey) : S('dictation.mode.help.no_cancel', voiceKey);
  const doubleTap = d.double_tap_send !== false;
  return (
    <Page id="dictation">
      {/* the one thing that stops dictation working: said on the pane's first screen, not only in its last row */}
      {on && models && !sel?.installed && !dl && (
        <div className="st-notice warn" role="status" data-testid="dictation-no-model">
          <Icon name="warning" size={16} />
          <span className="grow">{S('dictation.nomodel.notice', models.models.find((m) => m.id === models.recommended)?.name ?? '')}</span>
          <button className="primary" onClick={goModels}>{S('dictation.models.get_in_speech')}</button>
        </div>
      )}
      <Group id="dictation.main">
        {/* off: the rows stay where they are, dimmed (the Mac's .disabled(!enabled)) — the page doesn't reshuffle */}
        {(
          <div className={`st-set ${on ? '' : 'off'}`} inert={!on}>
            {portal ? (
              // GNOME owns the key (the GlobalShortcuts portal) and is asked for another
              <PortalKeyRow value={portalKey} />
            ) : (
              <DictationKeyRow d={d} onPick={(v) => set({ key: v })} reload={() => save({})} />
            )}
            <Row id="dictation.mode" detail={keyInline ? S(`dictation.mode.${mode}.detail`, keyInline) : null} help={modeHelp}>
              <Popup label={S('dictation.settings.mode')} value={mode} choices={(['auto', 'tap', 'hold'] as const).map((m) => [m, S(`dictation.mode.${m}`)] as [string, string])}
                onChange={(v) => set({ mode: v })} />
            </Row>
            {portal ? escOffered && <PortalCancelRow esc={escKey} bound={!!portalKey} /> : <CancelKeyRow d={d} onPick={(v) => set({ cancel_key: v })} reload={() => save({})} />}
            {/* a Toggle with the Mac's ⓘ (tap to check, double-tap to send) */}
            <Row id="dictation.double_tap" detail={keyInline ? S('dictation.settings.double_tap.key', keyInline) : S('dictation.settings.double_tap.detail')} help={S('dictation.settings.double_tap.help')}>
              <Switch on={doubleTap} label={S('dictation.settings.double_tap')} set={(v) => set({ double_tap_send: v ? undefined : false })} />
            </Row>
            {!portal && <Row id="dictation.modifier_tap">
              <Popup label={S('dictation.settings.modifier_tap')} value={tap} choices={[['double', S('dictation.mode.modifier.double')], ['single', S('dictation.mode.modifier.single')]]}
                onChange={(v) => set({ modifier_tap: v === 'double' ? undefined : v, modifier_tap_shift: undefined, modifier_tap_command: undefined })} />
            </Row>}
          </div>
        )}
      </Group>

      <Group id="dictation.voice">
        {(
          <div className={`st-set ${on ? '' : 'off'}`} inert={!on}>
            <Row id="dictation.mic" help={null}>
              <Popup label={S('dictation.mic.section')} value={typeof d.mic === 'string' && d.mic ? d.mic : ''} dividers={mics?.devices.length ? [1] : []}
                choices={[['', mics?.default ? `${S('dictation.mic.default')} (${mics.default})` : S('dictation.mic.default')], ...(mics?.devices ?? []).map((m) => [m, m] as [string, string]),
                  ...(typeof d.mic === 'string' && d.mic && !(mics?.devices ?? []).includes(d.mic) ? [[d.mic, d.mic] as [string, string]] : [])]}
                onChange={(v) => set({ mic: v || undefined })} />
            </Row>
            <OnlyMyVoiceRow on={d.only_my_voice === true} set={(v) => set({ only_my_voice: v ? true : undefined })} />
            <Toggle id="dictation.sounds" on={d.sounds !== false} set={(v) => set({ sounds: v ? undefined : false })} />
            <Toggle id="dictation.stop_sound" on={d.stop_sound === true} set={(v) => set({ stop_sound: v ? true : undefined })} />
          </div>
        )}
      </Group>

      <Group id="dictation.text">
        <div className={`st-set ${on ? '' : 'off'}`} inert={!on}>
          <Row id="dictation.default_style" detail={S(`dictation.style.${style}.detail`)}>
            <Popup label={S('dictation.style.default')} value={style} choices={STYLES.map((s) => [s, styleName(s)] as [StyleId, string])} onChange={setStyle} />
          </Row>
          {/* a disclosure, not a dialog: the whole row is its button and its chevron turns; none while polish is off, which
              tidies nothing anywhere */}
          {d.polish !== 'off' && (
            <div className="st-row st-disclose" data-setting="dictation.by_app" role="button" tabIndex={0} aria-expanded={byKind}
              onClick={() => setByKind((x) => !x)} onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), setByKind((x) => !x))}>
              <div className="st-text">
                <div className="st-row-title"><span>{S('dictation.style.by_app')}</span></div>
                <div className="st-detail">{byKindSummary}</div>
              </div>
              <div className="st-ctl"><Icon name="chevron-right" size={14} className={`st-chev ${byKind ? 'open' : ''}`} /></div>
            </div>
          )}
          {byKind && d.polish !== 'off' && (
            // what it opens sits in one inset block under it (an intro, the kinds, the two switches, the wait, the keys)
            <div className="st-inset">
              <p className="st-inset-lead">{S('dictation.style.by_app.intro')}</p>
              {CATEGORIES.map((c) => (
                <Row key={c} id={`dictation.cat.${c}`}>
                  <Popup label={S(`dictation.style.cat.${c}`)} value={styles[c] ?? ''} dividers={[1]}
                    choices={[['', S('dictation.style.follow', styleName(style))], ...STYLES.map((s) => [s, styleName(s)] as [string, string])]}
                    onChange={(v) => set({ styles: { ...styles, [c]: v || undefined } })} />
                </Row>
              ))}
              <Toggle id="dictation.suggest_lists" on={d.suggest_lists !== false} set={(v) => set({ suggest_lists: v ? undefined : false })} />
              <Toggle id="dictation.learn_styles" on={d.learn_styles !== false} set={(v) => set({ learn_styles: v ? undefined : false })} />
              <Row id="dictation.polish_timeout" detail={S('dictation.polish.timeout.detail')}>
                <Popup label={S('dictation.polish.timeout')} value={timeout}
                  choices={[...new Set([1, 2, 3, 4, 5, 10, 20, 30, 60, timeout])].sort((a, b) => a - b).map((x) => [x, S('dictation.polish.seconds', String(x))] as [number, string])}
                  onChange={(v) => setTimeoutS(v)} />
              </Row>
              {/* (GNOME's shortcuts hear no Shift by itself) */}
              {portal ? reformatKey && <p className="st-inset-foot">{S('dictation.style.keys.only_hotkey', reformatKey)}</p>
                : <p className="st-inset-foot">{reformatKey ? S('dictation.style.keys', reformatKey) : S('dictation.style.keys.no_hotkey')}</p>}
            </div>
          )}
        </div>
        <AppStyles d={d} set={set} off={!on} />
      </Group>

      <SavedInfo off={!on} />

      <Group id="dictation.translation">
        <div className={`st-set ${on ? '' : 'off'}`} inert={!on}>
          <Row id="dictation.translate" detail={autoNote(normTarget(d.translate_target), pair)}>
            <Popup label={S('dictation.translate.settings.title')} value={normTarget(d.translate_target)} wide dividers={[1]} choices={targetChoices(pair)}
              onChange={(v) => set({ translate_target: v === 'auto' ? undefined : v })} />
          </Row>
        </div>
        <Row id="dictation.translate_model" detail={uses(sum, 'translate', curated)}>
          <button onClick={goTranslate}>{S('models.uses.change')}</button>
        </Row>
      </Group>

      <Group id="dictation.data">
        {/* nothing is kept under "Don't keep": no recording to keep with it */}
        {days > 0 && (
          <Toggle id="dictation.keep_audio" on={d.keep_audio !== false} detail={S('dictation.history.keep_audio.detail.days', S('dictation.history.days', days))}
            set={(v) => set({ keep_audio: v ? undefined : false })} />
        )}
        <Row id="dictation.models" detail={modelLine} warn={!!models && !sel?.installed && !dl}>
          <button onClick={goModels}>{S(sel?.installed ? 'dictation.models.change' : 'dictation.models.get_in_speech')}</button>
        </Row>
      </Group>
    </Page>
  );
}

// ------------------------------------------------------------------ Only my voice

/** The switch, and beside it (once a voice is set up) Record Again / Delete (the Mac's onlyMyVoiceRow). Turning it on
 *  without a voice profile opens the passage to read; it turns on once the voice is learned (housekeeping.rs). */
function OnlyMyVoiceRow({ on, set }: { on: boolean; set: (v: boolean) => void }) {
  const [vp, setVp] = useState<VoiceprintStatus | null>(null);
  const [sheet, setSheet] = useState(false);
  const [menu, setMenu] = useState<MenuAt | null>(null);
  useEffect(() => {
    api.voiceprintStatus().then(setVp, () => {});
  }, []);
  const enrolled = !!vp?.enrolled;
  // Voice Profile ▾ (the Mac's RowMenu): the app's themed menu under the button, Delete last in the danger ink
  const entries: MenuEntry[] = [
    { label: S('dictation.voiceprint.again'), run: () => setSheet(true) },
    { label: S('dictation.voiceprint.delete'), danger: true, run: async () => {
      set(false);
      setVp(await api.voiceprintClear());
    } },
  ];
  return (
    <Row id="dictation.only_my_voice" detail={S(vp?.stale ? 'dictation.only_my_voice.stale' : 'dictation.only_my_voice.detail')} warn={!!vp?.stale}>
      {(enrolled || vp?.stale) && (
        <>
          <button className="st-small" aria-haspopup="menu" aria-expanded={!!menu}
            onClick={(e) => setMenu(menu ? null : { x: 0, y: 0, anchor: e.currentTarget, align: 'start' })}>
            {S('dictation.voiceprint.more')} <Icon name="chevron-down" size={11} />
          </button>
          {menu && <Menu entries={entries} at={menu} label={S('dictation.voiceprint.more')} onClose={() => setMenu(null)} />}
        </>
      )}
      {/* the sheet takes the focus: the switch's ring doesn't stay lit under its scrim */}
      <Switch on={on && enrolled} label={S('dictation.only_my_voice')} set={(v) => (v && !enrolled ? ((document.activeElement as HTMLElement | null)?.blur(), setSheet(true)) : set(v))} />
      {sheet && (
        <VoiceprintSheet ready={!!vp?.model_ready} onClose={() => setSheet(false)}
          onLearned={(st) => (setVp(st), setSheet(false), set(true))} />
      )}
    </Row>
  );
}

/** Reading the passage (the Mac's VoiceprintSheet): the text, the microphone's level, how much has been heard; the
 *  model downloads meanwhile. Done is there once enough was heard; the take also ends by itself. */
function VoiceprintSheet({ ready, onClose, onLearned }: { ready: boolean; onClose: () => void; onLearned: (s: VoiceprintStatus) => void }) {
  const [phase, setPhase] = useState<VoiceprintEvent['phase']>('idle');
  const [progress, setProgress] = useState(0);
  const [canFinish, setCanFinish] = useState(false);
  const [failed, setFailed] = useState<string | null>(null);
  const [downloading, setDownloading] = useState(!ready);
  const live = useRef(true);
  useEffect(() => {
    live.current = true;
    if (!ready) {
      api.voiceprintPrepare().then((r) => {
        if (!live.current) return;
        setDownloading(false);
        if (!r.ok) setFailed('network');
      }, () => live.current && (setDownloading(false), setFailed('network')));
    }
    const off = listen<VoiceprintEvent>('voiceprint://changed', (e) => {
      setPhase(e.phase);
      setProgress(e.progress ?? 0);
      setCanFinish(!!e.can_finish);
      if (e.failed) setFailed(e.failed);
      if (e.learned) onLearned({ enrolled: true, stale: false, model_ready: true });
    });
    const k = (e: KeyboardEvent) => e.key === 'Escape' && cancel();
    window.addEventListener('keydown', k);
    return () => {
      live.current = false;
      off();
      window.removeEventListener('keydown', k);
    };
  }, []);
  const cancel = () => {
    api.voiceprintStop(false).catch(() => {});
    onClose();
  };
  const failure = (c: string) =>
    c === 'too_short' ? S('dictation.voiceprint.too_short') : c === 'mic_failed' ? S('dictation.voiceprint.mic_failed') : c === 'network' ? S('dictation.voiceprint.network') : S('dictation.voiceprint.failed', c);
  const status = failed
    ? failure(failed)
    : phase === 'starting' ? S('dictation.voiceprint.starting')
      : phase === 'recording' ? S('dictation.voiceprint.recording')
        : phase === 'saving' ? S(downloading ? 'dictation.voiceprint.downloading' : 'dictation.voiceprint.saving', 28)
          : downloading ? S('dictation.voiceprint.downloading', 28) : '\u00a0';
  const recording = phase === 'recording';
  return (
    <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && cancel()}>
      <div className="sheet st-sheet vp-sheet" role="dialog" aria-label={S('dictation.voiceprint.title')} data-testid="voiceprint-sheet">
        <div className="st-col" style={{ padding: '18px 20px' }}>
          <h1 className="st-title">{S('dictation.voiceprint.title')}</h1>
          <p className="st-foot">{S('dictation.voiceprint.read')}</p>
          <div className={`st-well st-passage ${recording ? 'on' : ''}`}>{S('dictation.voiceprint.passage')}</div>
          <div className="st-passage-bar">
            <Icon name="mic" size={14} />
            <span className="st-bar"><span style={{ width: `${Math.round(progress * 100)}%` }} /></span>
          </div>
          <p className={`st-foot ${failed ? 'st-warn' : ''}`} aria-live="polite">{status}</p>
          <div className="st-ctl" style={{ marginTop: 12 }}>
            <span className="st-foot st-dim" style={{ marginRight: 'auto' }}>{S('dictation.voiceprint.private')}</span>
            <button onClick={cancel}>{S('dictation.voiceprint.cancel')}</button>
            {recording || phase === 'saving' ? (
              <button className="primary" disabled={!canFinish || phase === 'saving'} onClick={() => api.voiceprintStop(true)}>{S('dictation.voiceprint.done')}</button>
            ) : (
              <button className="primary" disabled={phase === 'starting'} onClick={() => (setFailed(null), setProgress(0), api.voiceprintStart().catch(() => setFailed('mic_failed')))}>{S('dictation.voiceprint.start')}</button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ Text & Translation

export function ScreenTextPane({ cfg, save, goModels, linux = false }: { cfg: Record<string, any>; save: Save; goModels: (row: string) => void; linux?: boolean }) {
  const st = cfg.record?.screen_text ?? {};
  const pair = useAutoPair(cfg.lang);
  // Linux: GNOME asks once before Blurt may take screenshots, and only with Blurt in front — so it is asked here
  // (screen_text_allow; the island's "Allow…" opens this row)
  const [allowed, setAllowed] = useState<boolean | null>(null);
  const [asking, setAsking] = useState(false);
  const [allowMsg, setAllowMsg] = useState<string | null>(null);
  useEffect(() => {
    if (linux) api.screenTextAllowed().then(setAllowed, () => setAllowed(false));
  }, [linux]);
  const allow = async () => {
    setAsking(true);
    setAllowMsg(null);
    const r = await api.screenTextAllow().catch((e) => ({ ok: false, code: 'failed', error: String(e) }));
    setAsking(false);
    setAllowed(r.ok);
    if (!r.ok) setAllowMsg(S(r.code === 'denied' ? 'screentext.allow.denied' : 'screentext.allow.failed'));
  };
  const tr = st.translate ?? {};
  const [sum] = useCloud();
  const curated = useCurated();
  // Copy (Alt+Shift+C)'s second reading by a cloud model (the Mac's refineRow): off unless the user turns it on here;
  // the model is Models → Copy Text from Screen's, and picking one there turns nothing on
  const reading = readsInCloud(cfg);
  const reader = sum?.routes?.vision;
  return (
    <Page id="screentext">
      <Group id="screentext.copy">
        {linux && (
          <Row id="screentext.allow" warn={allowed === false} detail={allowMsg ?? undefined}>
            {allowed
              ? <span className="st-have"><Icon name="check" size={13} />{S('screentext.allow.on')}</span>
              : <button className={allowed === false ? 'primary' : ''} disabled={asking || allowed === null} onClick={allow}>{S(asking ? 'screentext.allow.asking' : 'screentext.allow.button')}</button>}
          </Row>
        )}
        <Row id="screentext.refine" warn={reading && !!sum && !reader}
          detail={!reading ? S('settings.general.screen_text.detail.off') : reader ? S('models.uses.cloud', modelName(sum, curated, 'vision', reader)) : sum ? S('models.job.vision.none') : undefined}>
          {reading && sum && <button onClick={() => goModels(reader ? 'speech.vision' : 'speech.services')}>{S(reader ? 'models.uses.change' : 'models.services.add')}</button>}
          <Switch on={reading} label={S('settings.general.screen_text')} set={(on) => void save({ record: { screen_text: withReading(st, on) } })} />
        </Row>
      </Group>
      <Group id="screentext.translation">
        <Row id="screentext.translate" detail={autoNote(normTarget(tr.target), pair) ?? autoOthers(normTarget(tr.target), pair)}>
          {/* the same 240 px as dictation's target (the Mac's TranslateTargets.popupWidth): "Auto: 简体中文 ↔ English" whole */}
          <Popup label={S('settings.screen_text.translate', '')} value={normTarget(tr.target)} wide dividers={[1]} choices={targetChoices(pair)}
            onChange={(v) => save({ record: { screen_text: { ...st, translate: { cloud: tr.cloud ?? true, ...(v === 'auto' ? {} : { target: v }) } } } })} />
        </Row>
        <Row id="screentext.translate_model" detail={uses(sum, 'translate', curated)}>
          <button onClick={() => goModels('speech.translate')}>{S('models.uses.change')}</button>
        </Row>
      </Group>
    </Page>
  );
}

// ------------------------------------------------------------------ Models

/** where Volcengine Speech's App ID and Access Token are; the two are kept together as one Credential Manager item */
const VOLC_PAGE = 'https://console.volcengine.com/speech/app';
/** Volcengine Speech only where it can serve: someone in mainland China or who speaks Chinese (its accounts need
 *  mainland verification; VolcengineSpeech.offered) */
const volcOffered = () => {
  const langs = typeof navigator === 'undefined' ? [] : [...(navigator.languages ?? []), navigator.language];
  return langs.some((l) => /^(zh|yue)\b/i.test(l) || /-CN$/i.test(l));
};
/** a preset's string key: "volcengine-speech" → models.preset.volcengine_speech */
const presetKey = (p: string) => p.replace(/-/g, '_');
export const presetName = (p: string) => S(`models.preset.${presetKey(p)}`);
/** a job by its row's title (听写, 听写润色, 翻译, 截图取字) */
const jobTitle = (j: string) => S(j === 'polish' ? 'speech.purpose.polish' : j === 'translate' ? 'models.job.translate' : j === 'vision' ? 'models.job.vision' : 'speech.purpose.dictation');
/** a Custom Model check's failure in a line (cloud_custom_connect's codes). `regional`: the service has a region to
 *  choose, so a refused key may be one for the other region */
const customFailure = (code?: string, regional = false) => S(({
  address: 'models.check.address', model_id: 'models.check.model_id', no_key: 'models.check.no_key', key_spaces: 'models.key.spaces',
  key_characters: 'models.key.characters', auth: regional ? 'models.check.auth_region' : 'models.check.auth', balance: 'models.check.balance', denied: 'models.check.denied', network: 'models.check.network', timeout: 'models.check.network',
  rate_limited: 'models.check.rate', model: 'models.check.model', vision: 'models.check.vision', empty: 'models.check.empty', no_model: 'models.check.no_model',
} as Record<string, string>)[code ?? ''] ?? 'models.check.other');
/** Volcengine Speech's: no address to check there (the Mac's CloudText.speechFailure) */
const pairFailure = (code?: string) => S(({
  app_id: 'models.check.app_id', no_token: 'models.check.no_token', token: 'models.token.invalid', auth: 'models.check.pair_auth',
  network: 'models.check.offline', timeout: 'models.check.offline', quota: 'models.check.rate', privacy: 'speech.cloud.check.privacy',
} as Record<string, string>)[code ?? ''] ?? 'models.check.error');
/** a speech model's (transcribe.py check-cloud's codes) */
const speechFailure = (code?: string) => code === 'not_heard' ? S('models.check.not_heard')
  : S(`speech.cloud.check.${code === 'timeout' ? 'network' : ['auth', 'quota', 'network', 'privacy', 'no_key', 'model'].includes(code ?? '') ? code : 'other'}`);
/** the model ids to suggest for a service: Blurt's measured ones for these jobs there, then the ones its docs name */
const knownModels = (curated: Record<string, CuratedOption[]>, jobs: TextJob[], preset: string, ep?: Endpoint) =>
  [...new Set([...jobs.flatMap((j) => (curated[j] ?? []).filter((o) => o.service === preset).map((o) => o.model)), ...(ep?.known ?? [])])];
type Service = CloudSummary['services'][number];
/** what a connected service is called: its preset's name, or for the user's own address its name, else its host (the
 *  Mac's CloudStore.name) */
const serviceName = (s: Service) =>
  s.preset.startsWith('custom') ? s.name?.trim() || hostOf(s.base_url ?? '') || S(`models.preset.${presetKey(s.preset)}`) : S(`models.preset.${presetKey(s.preset)}`);
/** a job's pop-up value for Add Cloud Model… */
const ADD = '__add';
const NONE = '__none';
/** "<service>:<model>": a model id may itself have a ":" (OpenRouter's "…:free", Ollama's "qwen3:8b") */
const splitPick = (v: string): [string, string] => {
  const i = v.indexOf(':');
  return [v.slice(0, i), v.slice(i + 1)];
};

/** Dictation on a cloud recogniser (windows-models.md §Cloud recognition on a weak PC): Model Studio's measured speech
 *  model (asr.cloud, null = Qwen3-ASR Flash) or Volcengine's Seed-ASR. Only when the user chose it. */
export const dictateInCloud = (service: string, model: string) => dictateOn(service === 'dashscope' ? `${DS}|${model}` : model);
/** Dictation on a speech pop-up's value (the add window's `recognizer`). */
export const dictateOn = (v: string) => speechModel(v).then((id) => api.dictationUse(id));

/** A speech pop-up's value → the recogniser's id: Model Studio's runs any of its measured speech models, one row each
 *  ("qwen3-asr-flash|<model>"; the model is one for every job on it: asr.cloud, null = Qwen3-ASR Flash). */
const DS = 'qwen3-asr-flash';
async function speechModel(v: string): Promise<string> {
  const [id, model] = v.split('|');
  if (id !== DS) return v;
  await api.dashscopeSpeechModel(!model || model === DS ? null : model);
  return DS;
}

/** The measured cloud recognisers (curated.json `speech`) this PC may be offered: Volcengine only where its sheet is. */
export function speechOffers(curated: Record<string, CuratedOption[]>): CuratedOption[] {
  return (curated.speech ?? []).filter((o) => o.service !== 'volcengine-speech' || volcOffered());
}

type SheetJobs = { job: TextJob; on: boolean }[];
/** what the add window connected: the row it was opened from (or, from the services' row, every job it recognises speech
 *  for) then goes on `recognizer` */
export type Added = { summary: CloudSummary; service: string; preset: string; recognizer?: string };

/** The add window as the setup assistant opens it (the Mac's welcome row opens the same one): from its cloud recognition row
 *  (`row`) for dictation, else for any service not added yet. */
export function AddCloudModel({ connected, row = null, onClose, onDone }: { connected: CloudSummary | null; row?: JobRow | null; onClose: () => void; onDone: (a: Added) => void }) {
  const models = useCurated();
  const [jobs, setJobs] = useState<SheetJobs | null>(null);
  const [reads, setReads] = useState(false);
  useEffect(() => {
    api.settings().then((x) => setReads(readsInCloud(x.config)), () => {});
    api.status().then((st) => setJobs(sheetJobs(builds(st))), () => setJobs([]));
  }, []);
  if (!jobs || !Object.keys(models).length) return null;
  return <AddCloudSheet row={row} sum={connected} jobs={jobs} models={models} reads={reads} onClose={onClose} onDone={onDone} />;
}

/** Stop, beside a download's progress (dictation/commands.rs model_download_cancel: the child ends, partial files go). */
export function StopDownload() {
  // the same size as the Download it replaced
  return <button onClick={() => api.modelDownloadCancel().catch(() => {})}>{S('speech.download.stop')}</button>;
}

export function ModelsPane({ status, onToast }: { status: AppStatus; onToast: (m: string) => void }) {
  const win = status.platform === 'win';
  // dictation and its text jobs where dictation is built (Windows, Linux); the screen-text model where Copy Text is
  const { dictation: dict, screenText } = builds(status);
  const [sum, setSum] = useCloud();
  // the add window, and the row it was opened from (null: the services' own)
  const [adding, setAdding] = useState<{ row: JobRow | null } | null>(null);
  const [agentSheet, setAgentSheet] = useState(false);
  // Set Up with Agent… shows once an agent is installed here: the user pastes its instruction into that agent
  const [hasAgent, setHasAgent] = useState(false);
  useEffect(() => {
    api.detect({ login: false }).then((d) => setHasAgent(d.agents.some((a) => a.installed)), () => {});
  }, []);
  const { models, err, dl, failed, failedId, room, load, download } = useDictationModels();
  const rec = models?.models.find((m) => m.id === models.recommended);
  const jobsHere = sheetJobs({ dictation: dict, screenText });
  // Edit…'s sheet; Use for Dictation's question (`later`: asked by itself right after the service was added)
  const [editing, setEditing] = useState<Service | null>(null);
  const [askSpeech, setAskSpeech] = useState<{ preset: string; name: string; later: boolean } | null>(null);
  const installed = models?.models.filter((m) => m.installed && !cloudRecogniser(m.id)) ?? [];
  // the speech jobs (transcribe.py: asr.models per purpose, asr.auto) and the text jobs (record.cloud.jobs)
  const [asr, setAsr] = useState<{ auto: boolean; selected: Record<string, string>; models: AsrModel[] } | null>(null);
  const loadAsr = () => api.asrModels().then((r: any) => setAsr({ auto: r.auto !== false, selected: r.selected ?? {}, models: (r.models ?? []).filter((m: AsrModel) => m.role === 'asr') }), () => {});
  const [curated, setCurated] = useState<Record<string, CuratedOption[]>>({});
  // which text jobs were picked by hand (record.cloud.jobs); the summary's routes say what runs
  const [jobsCfg, setJobsCfg] = useState<Record<string, unknown>>({});
  const [seesInCloud, setSeesInCloud] = useState(false);
  const loadJobs = () => api.settings().then((x) => (setJobsCfg(x.config?.record?.cloud?.jobs ?? {}), setSeesInCloud(readsInCloud(x.config))), () => {});
  useEffect(() => {
    loadAsr();
    loadJobs();
    api.cloudCurated().then((c) => setCurated(c.jobs ?? {}), () => {});
  }, []);
  const dsModels = (curated.speech ?? []).filter((o) => o.service === 'dashscope');
  const dsName = (model?: string | null) => dsModels.find((o) => o.model === (model || DS))?.name ?? model ?? S('speech.purpose.none_yet');
  /** what a speech job runs on, by name */
  const speechName = (id?: string | null): string | undefined => !id ? undefined
    : id === DS ? dsName(models?.dashscope_model) : serviceModel(id)?.model
      ?? models?.models.find((m) => m.id === id)?.name ?? (asr?.models.find((m) => m.id === id)?.name as string | undefined);
  /** the pop-up's value for a recogniser: Model Studio's says which of its models */
  const speechValue = (id: string) => (id === DS && models?.dashscope_model ? `${DS}|${models.dashscope_model}` : id);
  /** A speech job's pop-up (the Mac's recognitionMenu): Automatic; the models on this computer; the connected services'
   *  models, then Add Cloud Model…, the one way to any other. */
  const speechMenu = (local: [string, string][], now: string | undefined, auto: boolean) => {
    const cloud: [string, string, string | undefined][] = [];
    if (models?.cloud_allowed !== false) {
      for (const s of (sum?.services ?? []).filter((x) => x.has_key)) {
        if (s.preset === 'dashscope') {
          cloud.push(...dsModels.map((o): [string, string, string] => [o.model === DS ? DS : `${DS}|${o.model}`, o.name, serviceName(s)]));
          // the one typed by hand it runs now
          const own = models?.dashscope_model;
          if (own && !dsModels.some((o) => o.model === own)) cloud.push([`${DS}|${own}`, own, `${serviceName(s)} · ${S('models.untested')}`]);
        }
        else if (RECOGNISER[s.preset]) cloud.push(...(curated.speech ?? []).filter((o) => o.service === s.preset).map((o): [string, string, string] => [o.model, o.name, serviceName(s)]));
        else cloud.push(...speechModels(s).map((m): [string, string, string] => [`cloud:${s.id}:${m}`, m, `${serviceName(s)} · ${S('models.untested')}`]));
      }
      // the keys of the user's own environment, while a job is on them
      if (now === 'openai-compatible') cloud.push([now, speechName(now) ?? now, undefined]);
    }
    const v = auto || !now ? 'auto' : speechValue(now);
    // a hand-picked model that isn't here (any more): said as None (the Mac's ModelPopUp), never a row that picks it
    const gone = v !== 'auto' && ![...local, ...cloud].some(([x]) => x === v);
    const head: [string, string][] = [...(gone ? [[NONE, S('speech.purpose.none_yet')] as [string, string]] : []), ['auto', S('win.models.auto')]];
    const at = head.length, add = at + local.length;
    const more = models?.cloud_allowed !== false;
    return {
      value: gone ? NONE : v,
      choices: [...head, ...local, ...cloud.map(([x, n]) => [x, n] as [string, string]), ...(more ? [[ADD, S('win.models.add_cloud')] as [string, string]] : [])],
      dividers: [at, ...(local.length && more ? [add] : [])],
      headers: { ...(local.length ? { [at]: S('models.job.this_mac') } : {}), ...(more ? { [add]: S('models.section.services') } : {}) } as Record<number, string>,
      hints: [...head, ...local].map((): string | undefined => undefined).concat(cloud.map((c) => c[2]), more ? [S(volcOffered() ? 'models.services.add.hint.speech' : 'models.services.add.hint.speech.global')] : []),
    };
  };
  const pickDict = async (v: string) => {
    if (v === ADD) return setAdding({ row: 'dictation' });
    if (v !== NONE) await api.dictationUse(v === 'auto' ? null : await speechModel(v));
    load();
  };
  /** A connected service's line: what uses it ("用于听写、翻译" / "未使用"), then where it is (region, host), whether it
   *  recognises speech (unless its Use for Dictation is beside it or dictation is on it already), Not tested. */
  const serviceLine = (s: Service): string => {
    if (!s.has_key) return S('models.service.no_key');
    const speechOn = hearing(s, [...(dict ? [{ row: 'dictation' as const, id: models?.selected_cloud ? models.selected : null }] : []),
      ...(['batch', 'note'] as const).map((row) => ({ row, id: asr?.selected?.[row] }))]);
    const used = [...speechOn.map((r) => S(`speech.purpose.${r}`)), ...usesOf(s, sum?.routes ?? {}, jobsHere.map((j) => j.job).filter((j) => j !== 'vision' || seesInCloud)).map(jobTitle)];
    const p = textPreset(s.preset);
    const parts = [used.length ? S('models.service.uses', listIn(used, lang())) : S('models.service.unused')];
    if (p && isCustom(p)) parts.push(hostOf(s.base_url ?? ''));
    else if (p && isRegional(p)) {
      const r = editStart(s).region;
      if (r) parts.push(S(`models.region.${r}`));
    }
    if (p && !isCustom(p) && s.base_url) parts.push(hostOf(s.base_url));
    if (SPEECH_PRESETS.includes(s.preset) && !offersDictation(s.preset, s.has_key, dict, models) && !speechOn.length) parts.push(S('models.service.speech'));
    const measured = (CURATED as readonly string[]).includes(s.preset) || Object.values(curated).some((os) => os.some((o) => o.service === s.preset));
    if (!measured) parts.push(S('models.untested'));
    return parts.filter(Boolean).join(' · ');
  };
  const dictateOnService = async (preset: string) => {
    setAskSpeech(null);
    await dictateInCloud(preset, RECOGNISER[preset]).catch((e) => onToast(String(e)));
    load();
  };
  const asrName = (id?: string) => speechName(id) ?? id ?? S('speech.purpose.none_yet');
  const choosePurpose = async (ps: ('batch' | 'note' | 'live')[], v: string) => {
    if (v === ADD) return setAdding({ row: ps[0] as JobRow });
    if (v === 'auto') await api.asrAutoApply();
    else if (v !== NONE) {
      // a hand-picked model for one purpose: automatic choice ends, the other purposes keep what they use now
      const id = await speechModel(v);
      await api.setSettings({ asr: { models: { ...(asr?.selected ?? {}), ...Object.fromEntries(ps.map((p) => [p, id])) }, auto: false } });
    }
    loadAsr();
    load();
  };
  /** The add window closed: its row on what it added; from the services' row, every speech job when it was for speech. */
  const added = async (a: Added, row: JobRow | null) => {
    setSum(a.summary);
    setAdding(null);
    loadJobs();
    const every = !row && a.recognizer;
    try {
      if (a.recognizer && (row === 'dictation' || (every && dict))) await pickDict(a.recognizer);
      if (a.recognizer && (row === 'batch' || row === 'note')) await choosePurpose([row], a.recognizer);
      if (a.recognizer && every) await choosePurpose(['batch', 'note', 'live'], a.recognizer);
    } catch (e) {
      onToast(String(e));
    }
    if (a.recognizer) return;
    // a service that recognises speech: asked once, never switched without the click
    const offered = !row && offersDictation(a.preset, true, dict, models);
    const asked = await askAboutCloud();
    if (asked || !offered) return;
    setAskSpeech({ preset: a.preset, name: presetName(a.preset), later: true });
    rememberAsked(RECOGNISER[a.preset]).catch(() => {});
  };
  const purposeRow = (p: 'batch' | 'note', icon: 'film' | 'mic') => {
    const now = asr?.selected?.[p];
    const here = (asr?.models ?? []).filter((m) => m.installed && m.runs_here !== false && m.local !== false);
    const { value, ...menu } = speechMenu(here.map((m) => [String(m.id), String(m.name ?? m.id)]), now, !asr || asr.auto);
    return (
      <Row key={p} id={`speech.${p}`} icon={icon} detail={asr?.auto ? S('speech.auto.using', S(`speech.purpose.${p}.detail`), asrName(now)) : undefined}>
        {asr ? <Popup label={S(`speech.purpose.${p}`)} value={value} {...menu} onChange={(v) => choosePurpose([p], v).catch((e) => onToast(String(e)))} />
          : <span className="st-detail">{S('speech.loading')}</span>}
      </Row>
    );
  };
  /** A text job's pop-up, in the same order (no text model runs on this computer): Automatic; each connected service's measured
   *  models and the ones added on it; Add Cloud Model…. */
  const jobValue = (job: TextJob) => {
    const c = jobsCfg[job], r = sum?.routes?.[job];
    // (translation without a service of its own follows polish)
    return c === 'local' && !routeOf(sum, job) ? 'local' : c && r ? `${r.service}:${r.model}` : 'auto';
  };
  const jobMenu = (job: TextJob) => {
    const rows: [string, string, string][] = [];
    for (const s of (sum?.services ?? []).filter((x) => x.has_key && x.preset !== 'volcengine-speech')) {
      const measured = (curated[job] ?? []).filter((o) => o.service === s.preset);
      rows.push(...measured.map((o): [string, string, string] => [`${s.id}:${o.model}`, o.name, serviceName(s)]));
      const own = (s.models?.[job] ?? []).filter((m) => !measured.some((o) => o.model === m));
      rows.push(...own.map((m): [string, string, string] => [`${s.id}:${m}`, m, `${serviceName(s)} · ${S('models.untested')}`]));
    }
    // a model picked elsewhere (an agent's setup, an older Blurt): kept, by its id
    const v = jobValue(job), r = sum?.routes?.[job];
    const svc = r ? sum?.services.find((x) => x.id === r.service) : undefined;
    if (v !== 'auto' && v !== 'local' && r && !rows.some(([x]) => x === v)) rows.push([v, modelName(sum, curated, job, r), [svc ? serviceName(svc) : '', S('models.untested')].filter(Boolean).join(' · ')]);
    // the closed pop-up says only Automatic or the model's name: what runs now is the row's detail (nothing cut off)
    const head: [string, string][] = [...(v === 'local' ? [['local', S('models.uses.none')] as [string, string]] : []), ['auto', S('win.models.auto')]];
    return {
      choices: [...head, ...rows.map(([x, n]) => [x, n] as [string, string]), [ADD, S('win.models.add_cloud')]] as [string, string][],
      dividers: [head.length],
      headers: { [head.length]: S('models.section.services') } as Record<number, string>,
      hints: [...head.map((): string | undefined => undefined), ...rows.map((x) => x[2]), S('models.services.add.hint.text')],
    };
  };
  const setJob = async (job: TextJob, v: string) => {
    if (v === ADD) return setAdding({ row: job });
    const [service, model] = v === 'auto' ? [null, null] : splitPick(v);
    setSum(await api.cloudJobSet(job, service, model));
    loadJobs();
  };
  const textJob = (job: TextJob, icon: 'wand' | 'character-bubble' | 'text-viewfinder') => {
    const r = routeOf(sum, job);
    const none = S(job === 'vision' ? 'models.job.vision.none' : 'models.job.none');
    // every row reads the same: what the feature does, then what it uses now (the Mac's "Models in use")
    const does = S(job === 'polish' ? 'models.job.polish.does' : job === 'translate' ? 'models.job.translate.detail' : 'models.job.vision.detail');
    return (
      <Row key={job} id={`speech.${job}`} icon={icon} detail={job === 'vision' && !seesInCloud ? S('models.job.vision.off') : !r ? none : S('speech.auto.using', does, modelName(sum, curated, job, r))}>
        <Popup label={jobTitle(job)} value={jobValue(job)} {...jobMenu(job)} onChange={(v) => setJob(job, v)} />
      </Row>
    );
  };
  const dictationRow = () => {
    const now = models?.configured ?? undefined;
    // the recommended one is Automatic's, not a row of its own while it is here
    const local = installed.filter((m) => !m.recommended || !rec?.installed || m.id === now).map((m) => [m.id, m.name] as [string, string]);
    const { value, ...menu } = speechMenu(local, now, !now);
    const runs = models?.ready || installed.length > 0 || models?.selected_cloud;
    const using = speechName(models?.selected_cloud || installed.some((m) => m.id === models?.selected) ? models?.selected : undefined) ?? (rec?.installed ? rec.name : installed[0]?.name);
    return (
      <Row id="speech.dictation" icon="character-cursor" warn={!!models && !runs}
        detail={!models ? S('speech.purpose.dictation.detail') : runs && using ? S('speech.auto.using', S('speech.purpose.dictation.detail'), using)
          : S(models.cloud_allowed === false ? 'win.models.dict_none' : 'win.models.dict_none_cloud')}>
        {models ? <Popup label={S('speech.purpose.dictation')} value={value} {...menu} onChange={(v) => pickDict(v).catch((e) => onToast(String(e)))} />
          : <span className="st-detail">{S('speech.loading')}</span>}
      </Row>
    );
  };
  return (
    <Page id="speech" lead={!models && !err ? S('speech.loading') : undefined}>
      {/* the one recommendation, only while it is missing (or coming down) */}
      {dict && rec && !rec.installed && (
        <Group id="speech.use" title={S('speech.section.mac')}>
          {/* with no speech model on this PC at all, dictation can't run: the line says so in the attention mark (the
              Dictation pane's notice), the Download beside it the one way out */}
          <Line title={S('speech.rec.title_size', mb(rec.size_mb))}
            detail={failed && failedId === rec.id ? (room ? roomLine(room) : S('win.models.failed_row')) : !installed.length && !dl ? S('dictation.nomodel.notice', rec.name) : S('speech.rec.line', S('speech.purpose.dictation'), rec.name)}
            warn={(failed && failedId === rec.id) || (!installed.length && !dl)}>
            {dl?.id === rec.id ? <><ModelProgress dl={dl} /><StopDownload /></>
              : failed && failedId === rec.id && room ? <button onClick={() => openSettings('storage')}>{S('models.show_storage')}</button>
              : <button className="primary" disabled={!!dl} onClick={() => download(rec.id)}>{S(failed && failedId === rec.id ? 'speech.rec.retry' : 'speech.download.button')}</button>}
          </Line>
        </Group>
      )}

      <Group id="speech.services" footer={S('models.sheet.note')}>
        {sum?.services.map((s) => (
          <Line key={s.id} icon="cloud" title={serviceName(s)} detail={serviceLine(s)} warn={!s.has_key} flash={`speech_service_${s.id}`}>
            {/* recognition goes to the cloud only by this click (and its question) */}
            {offersDictation(s.preset, s.has_key, dict, models) && (
              <button onClick={() => setAskSpeech({ preset: s.preset, name: serviceName(s), later: false })}>{S('models.service.use_dictation')}</button>
            )}
            <button onClick={() => setEditing(s)}>{S('models.service.edit')}</button>
          </Line>
        ))}
        <Line icon="plus" title={S('models.services.add.title')} detail={S('models.services.more.detail')}>
          {win && hasAgent && <button onClick={() => setAgentSheet(true)}>{S('models.agent.button')}</button>}
          <button className={sum?.services.length || (dict && rec && !rec.installed) ? '' : 'primary'} onClick={() => setAdding({ row: null })}>{S('models.services.add')}</button>
        </Line>
        {win && <AgentSetupProgress onChange={() => (api.cloudSummary().then(setSum, () => {}), load(), loadJobs(), loadAsr())} />}
      </Group>

      <Group id="speech.jobs">
        {purposeRow('batch', 'film')}
        {purposeRow('note', 'mic')}
        {dict && dictationRow()}
        {dict && textJob('polish', 'wand')}
        {dict && textJob('translate', 'character-bubble')}
        {screenText && textJob('vision', 'text-viewfinder')}
      </Group>

      {dict && models && (
        <Group id="speech.models" footer={err || (failed && !failedId ? S('win.models.failed') : undefined)}>
          {/* a failed download says so on its own row (Try Again); one coming down shows its progress where its button
              was, the row keeping its two lines and its height */}
          {models.models.filter((m) => !cloudRecogniser(m.id)).map((m) => {
            const broke = failed && failedId === m.id;
            return (
              <Line key={m.id} icon="waveform" title={m.name} badge={m.recommended && !m.installed ? S('models.recommended') : undefined} warn={broke}
                detail={broke ? `${mb(m.size_mb)} · ${S('win.models.failed_row')}` : dl?.id === m.id ? S('speech.rec.downloading', '').trim() : mb(m.size_mb)}>
                {m.installed ? (
                  <span className="st-have"><Icon name="check" size={13} />{S('win.models.installed')}</span>
                ) : dl?.id === m.id ? (
                  <><ModelProgress dl={dl} /><StopDownload /></>
                ) : (
                  <button disabled={!!dl} title={dl ? S('win.models.one_at_a_time') : undefined} onClick={() => download(m.id)}>{S(broke ? 'speech.rec.retry' : 'speech.download.button')}</button>
                )}
              </Line>
            );
          })}
        </Group>
      )}
      {adding && <AddCloudSheet row={adding.row} sum={sum} jobs={jobsHere} models={curated} reads={seesInCloud} onClose={() => setAdding(null)} onDone={(a) => added(a, adding.row)} />}
      {editing && <EditCloudSheet service={editing} onClose={() => setEditing(null)}
        onDone={(s) => {
          setSum(s);
          setEditing(null);
          loadJobs();
          loadAsr();
          load();
        }} />}
      {askSpeech && (
        <Confirm danger={false} title={S('models.speech.ask.title', askSpeech.name)} detail={S('models.speech.ask.message', askSpeech.name)}
          cancel={S(askSpeech.later ? 'models.speech.ask.later' : 'models.cancel')} ok={S('models.speech.ask.use')}
          onClose={() => setAskSpeech(null)} onOk={() => dictateOnService(askSpeech.preset)} />
      )}
      {agentSheet && <AgentSetupSheet onClose={() => setAgentSheet(false)} onToast={onToast} />}
    </Page>
  );
}

/** A new service's Region (a preset with two addresses) or Name and Address (the user's own). */
function NewServiceRows({ preset, region, setRegion, name, setName, baseUrl, setBaseUrl }: {
  preset: TextPreset;
  region: Region;
  setRegion: (r: Region) => void;
  name: string;
  setName: (n: string) => void;
  baseUrl: string;
  setBaseUrl: (b: string) => void;
}) {
  return (
    <>
      {isRegional(preset) && (
        <>
          <label className="cs-l">{S('models.sheet.region')}</label>
          <Popup label={S('models.sheet.region')} value={region} choices={[['china', S('models.region.china')], ['global', S('models.region.global')]]}
            onChange={(r) => setRegion(r as Region)} />
        </>
      )}
      {isCustom(preset) && (
        <>
          <label className="cs-l" htmlFor="cm-name">{S('models.sheet.name')}</label>
          <input id="cm-name" className="st-field" autoComplete="off" spellCheck={false} placeholder={S('models.sheet.name.placeholder')} value={name}
            onChange={(e) => setName(e.target.value)} />
          <label className="cs-l" htmlFor="cm-base">{S('models.sheet.base_url')}</label>
          <input id="cm-base" className="st-field" autoComplete="off" spellCheck={false} placeholder="https://example.com/v1" value={baseUrl}
            onChange={(e) => setBaseUrl(e.target.value)} />
        </>
      )}
    </>
  );
}

/** What the add window starts from (the Mac's CloudServiceSheetModel): the services added already that can do the row's job, and
 *  the new ones. */
function sheetServices(sum: CloudSummary | null, row: JobRow | null, models: Record<string, CuratedOption[]>) {
  const all = sum?.services ?? [];
  const speech = isSpeechRow(row);
  const there = all.filter((s) => (speech ? hears(s.preset) : s.preset !== 'volcengine-speech' || (!row && !s.has_key)));
  // the measured ones first: DeepSeek leads the text jobs
  const measured = !row ? CURATED : [...new Set((models[speech ? 'speech' : row] ?? []).map((o) => o.service))]
    .sort((a, b) => (speech ? 0 : Number(b === 'deepseek') - Number(a === 'deepseek')));
  return { there, measured, ...addSheetServices(all.map((s) => s.preset), volcOffered(), row, measured) };
}

/** a model from the pop-up, or typed under Custom… */
type Pick = { picked: string; typed: string };
const OWN = '__own';
const pickOf = (choices: [string, string][]): Pick => ({ picked: choices[0]?.[0] ?? OWN, typed: '' });
const modelOf = (p: Pick) => (p.picked === OWN ? p.typed.trim() : p.picked);

/** The Model row: the measured or known models, then Custom… with a field for any id (`known`: ids worth suggesting in it). */
function ModelRow({ id, title, choices, known = [], pick, onPick, onEnter, autoFocus }: {
  id: string; title: string; choices: [string, string][]; known?: string[]; pick: Pick; onPick: (p: Pick) => void; onEnter: () => void; autoFocus?: boolean;
}) {
  return (
    <>
      <label className="cs-l" htmlFor={id}>{title}</label>
      <div className="cs-f">
        {choices.length > 0 && <Popup label={title} value={pick.picked} choices={[...choices, [OWN, S('models.sheet.model.custom')]]} dividers={[choices.length]} onChange={(v) => onPick({ ...pick, picked: v })} />}
        {pick.picked === OWN && (
          <input id={id} className="st-field" autoComplete="off" spellCheck={false} placeholder={S('models.other.placeholder')} aria-label={title} value={pick.typed}
            list={known.length ? `${id}-known` : undefined} autoFocus={autoFocus || choices.length > 0}
            onChange={(e) => onPick({ ...pick, typed: e.target.value })} onKeyDown={(e) => e.key === 'Enter' && onEnter()} />
        )}
        {pick.picked === OWN && known.length > 0 && <datalist id={`${id}-known`}>{known.map((m) => <option key={m} value={m} />)}</datalist>}
      </div>
    </>
  );
}

/** Add Cloud Model, the one window that adds one (the Mac's CloudServiceSheet): the service — one added already, or a new one with
 *  its region, address and key —, then the model for the row it was opened from. Opened from the services' own row, a service
 *  Blurt never measured says what it is for. Connect runs each job once first and saves nothing unless all pass (cloud_add). A
 *  pasted key whose start names a service in the list picks it. */
function AddCloudSheet({ row, sum, jobs, models, reads, onClose, onDone }: {
  row: JobRow | null;
  sum: CloudSummary | null;
  /** the text jobs this build has, and whether 用于 starts with each */
  jobs: SheetJobs;
  models: Record<string, CuratedOption[]>;
  /** "More accurate recognition" is on: only then is a screenshot sent */
  reads: boolean;
  onClose: () => void;
  onDone: (a: Added) => void;
}) {
  const { there, measured, curated, others } = sheetServices(sum, row, models);
  const speechRow = isSpeechRow(row);
  const offered = [...curated, ...others];
  // the first measured service that isn't there yet, else one that is, else any
  const [choice, setChoice] = useState(() => (curated[0] ? `new:${curated[0]}` : row && there[0] ? `svc:${there[0].id}` : `new:${offered[0]}`));
  const existing = choice.startsWith('svc:') ? there.find((s) => `svc:${s.id}` === choice) : undefined;
  const preset = existing?.preset ?? choice.slice(4);
  const tp = textPreset(preset);
  const pair = preset === 'volcengine-speech';
  // the address, region, name and key are asked for: a new service, or one whose key is gone
  const asks = !existing?.has_key;
  const start = existing ? editStart(existing) : null;
  const [region, setRegion] = useState<Region>(() => systemRegion());
  const [baseUrl, setBaseUrl] = useState(start?.baseUrl ?? '');
  const [name, setName] = useState(existing?.name ?? '');
  const [key, setKey] = useState('');
  const [appId, setAppId] = useState('');
  const [checked, setChecked] = useState<Set<TextJob>>(() => new Set(jobs.filter((j) => j.on).map((j) => j.job)));
  const [forSpeech, setForSpeech] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const reg = tp && isRegional(tp) ? (asks ? region : start?.region ?? null) : null;
  const ep = tp ? endpointOf(tp, reg) : undefined;
  // what is asked for: the row's job; from the services' row, what a service without a measured model is for
  const asksUses = !row && !pair && (!!existing || !(measured as readonly string[]).includes(preset));
  const canHear = hears(preset);
  const textJobs: TextJob[] = row && !speechRow ? [row as TextJob] : asksUses ? jobs.filter((j) => checked.has(j.job)).map((j) => j.job) : [];
  const asksSpeech = speechRow || (asksUses && forSpeech && canHear);
  const choicesFor = (p: string, svc?: Service): { text: [string, string][]; speech: [string, string][] } => {
    const r = svc ? editStart(svc).region : region;
    return {
      text: row && !speechRow ? (models[row] ?? []).filter((o) => o.service === p && (!r || !o.regions?.length || o.regions.includes(r))).map((o) => [o.model, o.name]) : [],
      speech: RECOGNISER[p] ? (p === 'dashscope' ? (models.speech ?? []).filter((o) => o.service === p).map((o) => [o.model, o.name]) : [])
        : knownSpeech(svc ?? { preset: p }).map((m) => [m, m]),
    };
  };
  const { text: textChoices, speech: speechChoices } = choicesFor(preset, existing);
  const [textPick, setTextPick] = useState<Pick>(() => pickOf(textChoices));
  const [speechPick, setSpeechPick] = useState<Pick>(() => pickOf(speechChoices));
  useEffect(() => {
    const k = (e: KeyboardEvent) => e.key === 'Escape' && !busy && onClose();
    window.addEventListener('keydown', k);
    return () => window.removeEventListener('keydown', k);
  }, [onClose, busy]);
  useEffect(() => {
    // the App ID is no secret: shown again, so a new token can go with it
    if (pair) api.cloudSpeechAppId().then((a) => a && setAppId((x) => x || a), () => {});
  }, [pair]);
  const pick = (c: string) => {
    if (c === choice) return;
    const svc = there.find((s) => `svc:${s.id}` === c), p = svc?.preset ?? c.slice(4), of = choicesFor(p, svc), s = svc ? editStart(svc) : null;
    setChoice(c);
    setKey('');
    setBaseUrl(s?.baseUrl ?? '');
    setName(svc?.name ?? '');
    if (s?.region) setRegion(s.region);
    setTextPick(pickOf(of.text));
    setSpeechPick(pickOf(of.speech));
    setMsg(null);
  };
  const keyChanged = (k: string) => {
    setMsg(null);
    // a key whose start names its service: that service when it is in the list (not over an address the user typed for their
    // own); one already added says where it goes instead
    const d = existing ? null : detectKey(k);
    if (d && d !== preset && !(tp && isCustom(tp) && baseUrl.trim())) {
      if (offered.includes(d)) pick(`new:${d}`);
      else if (there.some((s) => s.preset === d)) setMsg(S('models.key.custom', presetName(d)));
      else if (speechRow && !hears(d)) setMsg(S('models.key.not_speech', presetName(d)));
    }
    setKey(k);
  };
  const noKey = !!tp && isCustom(tp) && onThisComputer(baseUrl); // a server on this computer asks for none
  const ready = (!textJobs.length || !!modelOf(textPick)) && (!asksSpeech || pair || !!modelOf(speechPick)) && (!asksUses || textJobs.length > 0 || asksSpeech)
    && (!asks || (pair ? !!appId.trim() && !!key.trim() : (!!key.trim() || noKey) && (!tp || !isCustom(tp) || !!baseUrl.trim())));
  const connect = async () => {
    setBusy(true);
    setMsg(null);
    try {
      const own = asks && !!tp && (isCustom(tp) || !!existing?.base_url);
      const r = await api.cloudAdd({
        row, service: existing?.id ?? null, preset: existing ? null : preset, region: asks ? reg : null, baseUrl: own ? baseUrl.trim() : null,
        name: asks && tp && isCustom(tp) ? name.trim() : null, appId: pair ? appId.trim() : null, key: key.trim(),
        jobs: textJobs, model: modelOf(textPick), speech: asksSpeech, speechModel: pair ? '' : modelOf(speechPick),
      });
      if (r.ok) return onDone({ summary: r.summary ?? (await api.cloudSummary()), service: r.service ?? preset, preset, recognizer: speechRow || asksSpeech ? r.recognizer : undefined });
      if (pair) setMsg(pairFailure(r.code));
      else if (r.job === 'speech') setMsg(textJobs.length ? S('models.check.speech_failed', speechFailure(r.code)) : speechFailure(r.code));
      else setMsg(r.job && !row ? S('models.check.job_failed', jobTitle(r.job), customFailure(r.code, !!reg)) : customFailure(r.code, !!reg));
    } catch (e) {
      setMsg(String(e));
    }
    setBusy(false);
  };
  const enter = () => ready && !busy && connect();
  const page = pair ? VOLC_PAGE : ep?.page;
  const best = speechRow ? measured[0] : 'deepseek';
  const choices: [string, string][] = [
    ...there.map((s) => [`svc:${s.id}`, serviceName(s)] as [string, string]),
    ...offered.map((id) => [`new:${id}`, id === best ? S('models.preset.recommended', presetName(id)) : presetName(id)] as [string, string]),
  ];
  const own = others.findIndex((id) => id.startsWith('custom-'));
  const dividers = [...new Set([there.length, there.length + curated.length, ...(own >= 0 ? [there.length + curated.length + own] : [])])].filter((i) => i > 0 && i < choices.length);
  const both = textJobs.length > 0 && asksSpeech;
  const speech = asksSpeech || pair;
  // what goes to the service, by what it is for, and where the key is kept (the Mac's CloudServiceSheet.note)
  // added for everything: the jobs that then run on it (DeepSeek gets no screenshots by itself: cloud.rs measured_default)
  const measuredHere = jobs.map((j) => j.job).filter((j) => (models[j] ?? []).some((o) => o.service === preset) && (j !== 'vision' || (reads && preset !== 'deepseek')));
  const sent = textJobs.length || asksUses || speech ? textJobs : takesUp(sum, existing?.id, measuredHere);
  const images = sent.includes('vision'), text = sent.some((j) => j !== 'vision');
  const what = speech ? (text ? (images ? 'all' : 'audio_text') : images ? 'audio_images' : 'audio') : text ? (images ? 'text_images' : 'text') : images ? 'images' : '';
  const keyNote = S(pair ? 'models.sheet.note.pair' : 'models.sheet.note');
  const note = noKey || !what ? keyNote : [S(`models.sheet.sends.${what}`), keyNote].join(/^zh/i.test(lang()) ? '' : ' ');
  return (
    <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && !busy && onClose()}>
      <div className="sheet st-sheet cloud-sheet" role="dialog" aria-label={S('models.sheet.add_title')} data-testid="cloud-sheet">
        <div className="st-col" style={{ padding: '20px 24px' }}>
          <h1 className="st-title">{S('models.sheet.add_title')}</h1>
          <p className="st-foot cs-lead">{note}</p>
          {/* one form grid: the labels right-aligned in one column, every control the same width beside them, the
              link to get a key under the field it fills (the Mac's sheet) */}
          <div className="cs-form">
            <label className="cs-l">{S('models.sheet.service')}</label>
            <Popup label={S('models.sheet.service')} value={choice} choices={choices} dividers={dividers} onChange={pick} />
            {asks && tp && <NewServiceRows preset={tp} region={region} setRegion={(r) => (setRegion(r), setBaseUrl(existing ? regionAddress(tp, baseUrl, r) : ''), setMsg(null))}
              name={name} setName={setName} baseUrl={baseUrl} setBaseUrl={(b) => (setBaseUrl(b), setMsg(null))} />}
            {asks && pair && (
              <>
                <label className="cs-l" htmlFor="cs-app">{S('models.sheet.app_id')}</label>
                <input id="cs-app" className="st-field" autoComplete="off" spellCheck={false} placeholder={S('models.sheet.app_id.placeholder')} value={appId} autoFocus
                  onChange={(e) => (setAppId(e.target.value), setMsg(null))} />
              </>
            )}
            {asks && (
              <>
                <label className="cs-l" htmlFor="cs-key">{S(pair ? 'models.sheet.token' : 'models.sheet.key')}</label>
                <div className="cs-f">
                  <input id="cs-key" className="st-field" type="password" autoComplete="off" spellCheck={false} autoFocus={!pair}
                    placeholder={S(pair ? 'models.sheet.token.placeholder' : noKey ? 'models.sheet.key.optional' : 'models.sheet.key.placeholder')} value={key}
                    onChange={(e) => keyChanged(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && enter()} />
                  {page && <span className="cs-get"><TextLink ink onClick={() => api.openUrl(page)}>{S('models.sheet.key.get')}</TextLink></span>}
                </div>
              </>
            )}
            {asksUses && (
              <>
                <label className="cs-l cs-jobs-l">{S('models.sheet.use_for')}</label>
                <div className="cs-jobs" role="group" aria-label={S('models.sheet.use_for')}>
                  {canHear && (
                    <label className="cs-job">
                      <input type="checkbox" checked={forSpeech} onChange={(e) => (setForSpeech(e.target.checked), setMsg(null))} />
                      <span>{S('speech.purpose.recognition')}</span>
                    </label>
                  )}
                  {jobs.map(({ job }) => (
                    <label key={job} className="cs-job">
                      <input type="checkbox" checked={checked.has(job)}
                        onChange={(e) => (setChecked((c) => {
                          const n = new Set(c);
                          if (e.target.checked) n.add(job);
                          else n.delete(job);
                          return n;
                        }), setMsg(null))} />
                      <span>{jobTitle(job)}</span>
                    </label>
                  ))}
                </div>
              </>
            )}
            {textJobs.length > 0 && <ModelRow id="cs-model" title={S(!both ? 'models.sheet.model' : text ? 'models.sheet.model.text' : 'models.sheet.model.images')} choices={textChoices} known={knownModels(models, textJobs, preset, ep)}
              pick={textPick} onPick={(p) => (setTextPick(p), setMsg(null))} onEnter={enter} autoFocus={!asks} />}
            {asksSpeech && !pair && <ModelRow id="cs-speech" title={S(both ? 'models.sheet.model.speech' : 'models.sheet.model')} choices={speechChoices}
              pick={speechPick} onPick={(p) => (setSpeechPick(p), setMsg(null))} onEnter={enter} autoFocus={!asks} />}
          </div>
          {msg && <p className="st-foot st-warn">{msg}</p>}
          <div className="st-ctl" style={{ marginTop: 16 }}>
            <button disabled={busy} onClick={onClose}>{S('models.cancel')}</button>
            <button className="primary" disabled={!ready || busy} onClick={connect}>{S(busy ? 'win.cloud.testing' : asks ? 'models.sheet.connect' : 'models.sheet.add')}</button>
          </div>
        </div>
      </div>
    </div>
  );
}

/** A connected service's sheet, Edit… (the Mac's CloudServiceSheet(editing:)): Region where its preset has two addresses,
 *  Name for the user's own, the address, and the key — never shown back, its field says whether one is saved; Volcengine
 *  Speech has its App ID and Access Token. Done saves to the same service (cloud_edit), so the jobs on it stay; a new key
 *  is tried first. Test tries what the sheet says and saves nothing. */
function EditCloudSheet({ service, onClose, onDone }: { service: Service; onClose: () => void; onDone: (s: CloudSummary) => void }) {
  const start = editStart(service);
  const [region, setRegion] = useState(start.region);
  const [baseUrl, setBaseUrl] = useState(start.baseUrl);
  const [name, setName] = useState(service.name ?? '');
  const [appId, setAppId] = useState('');
  const [key, setKey] = useState('');
  const [busy, setBusy] = useState<'test' | 'save' | null>(null);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  // Model Studio and OpenAI: what their speech recogniser said to the same Test
  const [speech, setSpeech] = useState<string | null>(null);
  const [removing, setRemoving] = useState(false);
  const tp = textPreset(service.preset);
  const pair = service.preset === 'volcengine-speech';
  const title = serviceName(service);
  // an answer that comes after something was changed, or after the sheet closed, is about neither
  const asked = useRef(0);
  useEffect(() => () => void asked.current++, []);
  useEffect(() => {
    // Remove's question takes its own Esc (it prevents the default): the sheet stays
    const k = (e: KeyboardEvent) => e.key === 'Escape' && !e.defaultPrevented && busy !== 'save' && !removing && onClose();
    window.addEventListener('keydown', k);
    return () => window.removeEventListener('keydown', k);
  }, [onClose, busy, removing]);
  useEffect(() => {
    // the App ID is no secret: shown again, so a new token can go with it
    if (pair) api.cloudSpeechAppId().then((a) => a && setAppId((x) => x || a), () => {});
  }, [pair]);
  const changed = () => {
    asked.current++;
    setBusy(null);
    setMsg(null);
    setSpeech(null);
  };
  const ready = (service.has_key || !!key.trim()) && (pair ? !!appId.trim() : !!baseUrl.trim());
  const run = async (test: boolean) => {
    const n = ++asked.current;
    const a = { id: service.id, region, baseUrl: pair ? null : baseUrl.trim(), key: key.trim() };
    setBusy(test ? 'test' : 'save');
    setMsg(null);
    setSpeech(null);
    if (test && service.can_test !== false && (service.preset === 'dashscope' || speechModels({ ...service, base_url: baseUrl.trim() }).length > 0)) {
      api.cloudEditSpeech(a).then((r) => {
        if (n !== asked.current) return;
        setSpeech(r.ok ? S('models.check.speech_ok', r.ms ?? 0) : S('models.check.speech_failed', speechFailure(r.code)));
      }, () => {});
    }
    try {
      const r = await api.cloudEdit({ ...a, name: tp && isCustom(tp) ? name.trim() : null, appId: pair ? appId.trim() : null, test });
      if (n !== asked.current) return;
      if (r.ok && !test) return onDone(r.summary ?? (await api.cloudSummary()));
      setMsg(r.ok ? { ok: true, text: S('models.check.ok', r.ms ?? 0) } : { ok: false, text: pair ? pairFailure(r.code) : customFailure(r.code, !!region) });
    } catch (e) {
      if (n !== asked.current) return;
      setMsg({ ok: false, text: String(e) });
    }
    setBusy(null);
  };
  const onEnter = (e: React.KeyboardEvent) => e.key === 'Enter' && ready && !busy && run(false);
  const page = tp ? endpointOf(tp, region)?.page : VOLC_PAGE;
  return (
    <>
      <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && busy !== 'save' && onClose()}>
        <div className="sheet st-sheet cloud-sheet" role="dialog" aria-label={title} data-testid="cloud-edit-sheet">
          <div className="st-col" style={{ padding: '20px 24px' }}>
            <h1 className="st-title">{title}</h1>
            <p className="st-foot cs-lead">{S(pair ? 'models.sheet.note.pair' : 'models.sheet.note')}</p>
            <div className="cs-form">
              {tp && isRegional(tp) && region && (
                <>
                  <label className="cs-l">{S('models.sheet.region')}</label>
                  <Popup label={S('models.sheet.region')} value={region} disabled={busy === 'save'} choices={[['china', S('models.region.china')], ['global', S('models.region.global')]]}
                    onChange={(r) => (setRegion(r as Region), setBaseUrl(regionAddress(tp, baseUrl, r as Region)), changed())} />
                </>
              )}
              {tp && isCustom(tp) && (
                <>
                  <label className="cs-l" htmlFor="ce-name">{S('models.sheet.name')}</label>
                  <input id="ce-name" className="st-field" autoComplete="off" spellCheck={false} placeholder={S('models.sheet.name.placeholder')} value={name}
                    disabled={busy === 'save'} onChange={(e) => setName(e.target.value)} onKeyDown={onEnter} />
                </>
              )}
              {pair ? (
                <>
                  <label className="cs-l" htmlFor="ce-app">{S('models.sheet.app_id')}</label>
                  <input id="ce-app" className="st-field" autoComplete="off" spellCheck={false} placeholder={S('models.sheet.app_id.placeholder')} value={appId}
                    disabled={busy === 'save'} onChange={(e) => (setAppId(e.target.value), changed())} onKeyDown={onEnter} />
                </>
              ) : (
                <>
                  <label className="cs-l" htmlFor="ce-base">{S('models.sheet.base_url')}</label>
                  <input id="ce-base" className="st-field" autoComplete="off" spellCheck={false} placeholder="https://example.com/v1" value={baseUrl}
                    disabled={busy === 'save'} onChange={(e) => (setBaseUrl(e.target.value), changed())} onKeyDown={onEnter} />
                </>
              )}
              <label className="cs-l" htmlFor="ce-key">{S(pair ? 'models.sheet.token' : 'models.sheet.key')}</label>
              <div className="cs-f">
                <input id="ce-key" className="st-field" type="password" autoComplete="off" spellCheck={false} autoFocus disabled={busy === 'save'}
                  placeholder={S(`models.sheet.${pair ? 'token' : 'key'}.${service.has_key ? 'stored' : 'placeholder'}`)} value={key}
                  onChange={(e) => (setKey(e.target.value), changed())} onKeyDown={onEnter} />
                {page && <span className="cs-get"><TextLink ink onClick={() => api.openUrl(page)}>{S('models.sheet.key.get')}</TextLink></span>}
              </div>
            </div>
            <div className="cs-said" role="status">
              {msg && <p className={`st-foot ${msg.ok ? 'cs-ok' : 'st-warn'}`}>{msg.text}</p>}
              {speech && <p className="st-foot">{speech}</p>}
            </div>
            <div className="st-ctl cs-edit-foot">
              <button className="cs-test" disabled={!ready || !!busy || service.can_test === false} onClick={() => run(true)}>{S(busy === 'test' ? 'win.cloud.testing' : 'models.sheet.test')}</button>
              <button disabled={busy === 'save'} onClick={() => setRemoving(true)}>{S('models.remove.button')}</button>
              <button disabled={busy === 'save'} onClick={onClose}>{S('models.cancel')}</button>
              <button className="primary" disabled={!ready || !!busy} onClick={() => run(false)}>{S(busy === 'save' ? 'win.cloud.testing' : 'models.sheet.done')}</button>
            </div>
          </div>
        </div>
      </div>
      {removing && (
        <Confirm title={S('models.remove.title', title)} detail={S('models.remove.message')} cancel={S('models.cancel')} ok={S('models.remove.confirm')}
          onClose={() => setRemoving(false)} onOk={async () => onDone(await api.cloudDisconnect(service.id))} />
      )}
    </>
  );
}

// ------------------------------------------------------------------ Set Up with Agent…

/** One step of what the agent did, in the Mac's words (AgentSetupProgress.text). */
function stepText(s: AgentSetupStep): string {
  const job = jobTitle;
  const name = s.name || s.subject;
  switch (s.kind) {
    case 'connect': return S(s.state === 'running' ? 'models.agent.step.connecting' : s.state === 'done' ? 'models.agent.step.connected' : 'models.agent.step.connect_failed', name);
    case 'use': return s.state === 'failed' ? S('models.agent.step.use_failed', job(s.subject)) : S('models.agent.step.use', job(s.subject), name);
    case 'download': return S(s.state === 'running' ? 'models.agent.step.downloading' : s.state === 'done' ? 'models.agent.step.downloaded' : 'models.agent.step.download_failed', name);
    default: return S(s.state === 'running' ? 'models.agent.step.verifying' : s.state === 'done' ? 'models.agent.step.verified' : 'models.agent.step.verify_failed');
  }
}

/** The instruction to paste into the user's own agent (the Mac's AgentSetupInstruction): the setup guide and setup.py. */
function useInstruction() {
  const [text, setText] = useState('');
  useEffect(() => {
    api.agentSetupInstruction().then((p) => setText(S('models.agent.prompt', p.guide, p.setup)), () => {});
  }, []);
  return text;
}

/** "Set Up Models with an Agent": the instruction to copy into the user's own agent; its calls to Blurt's control
 *  endpoint ask the user to Allow first (control.rs). */
function AgentSetupSheet({ onClose, onToast }: { onClose: () => void; onToast: (m: string) => void }) {
  const instruction = useInstruction();
  const [copied, setCopied] = useState(false);
  useEffect(() => {
    const k = (e: KeyboardEvent) => e.key === 'Escape' && !e.defaultPrevented && onClose();
    window.addEventListener('keydown', k);
    return () => window.removeEventListener('keydown', k);
  }, [onClose]);
  return (
    <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="sheet st-sheet" role="dialog" aria-label={S('models.agent.sheet.title')} data-testid="agent-setup-sheet">
        <div className="st-col" style={{ padding: '18px 20px' }}>
          <h1 className="st-title">{S('models.agent.sheet.title')}</h1>
          <p className="st-foot">{S('models.agent.sheet.detail')}</p>
          <div className="st-well st-instruction" tabIndex={0}>{instruction}</div>
          <p className="st-foot">{S('models.agent.note')}</p>
          <div className="st-ctl" style={{ marginTop: 12 }}>
            <button onClick={onClose}>{S(copied ? 'models.sheet.done' : 'models.cancel')}</button>
            <button className="primary" disabled={!instruction} onClick={() => api.copyText(instruction).then(() => setCopied(true), (e) => onToast(String(e)))}>
              <Icon name={copied ? 'check' : 'copy'} size={13} /> {S(copied ? 'models.agent.sheet.copied' : 'models.agent.sheet.copy')}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}

/** The live list (the Mac's AgentSetupProgressView): who is setting up, Stop (Done once it is over),
 *  then one line per thing done. `onChange`: a step finished — the pane reads its rows again. */
function AgentSetupProgress({ onChange }: { onChange: () => void }) {
  const [st, setSt] = useState<AgentSetupState | null>(null);
  const done = useRef(0);
  useEffect(() => {
    api.agentSetupState().then(setSt, () => {});
    return listen<AgentSetupState>('agent-setup://changed', (p) => {
      setSt(p);
      const n = (p.steps ?? []).filter((s) => s.state !== 'running').length;
      if (n !== done.current) {
        done.current = n;
        onChange();
      }
    });
  }, []);
  if (!st || (!st.active && !(st.steps ?? []).length)) return null;
  const title = st.active ? (st.agent ? S('models.agent.active', st.agent) : S('models.agent.active.unknown')) : S('models.agent.ended');
  return (
    <>
      <Line icon="terminal" title={title} flash="speech_agent_setup">
        {st.active ? <button onClick={() => api.agentSetupStop().then(setSt)}>{S('models.agent.stop')}</button>
          : <button onClick={() => api.agentSetupDismiss().then(setSt)}>{S('models.sheet.done')}</button>}
      </Line>
      {(st.steps ?? []).map((s, i) => (
        <div key={i} className="st-row st-step" data-state={s.state}>
          <span className="st-icon">{s.state === 'running' ? <span className="st-spin" /> : <Icon name={s.state === 'done' ? 'check' : 'x'} size={12} />}</span>
          <span className="st-detail">{stepText(s)}</span>
        </div>
      ))}
    </>
  );
}

// ------------------------------------------------------------------ the Welcome's cloud row (onboarding owns it)

const OLD_PRESETS = [
  { id: 'deepseek', page: 'https://platform.deepseek.com/api_keys' },
  { id: 'dashscope', page: 'https://bailian.console.aliyun.com/?tab=model#/api-key' },
] as const;

export function CloudSettings({ onToast, onChange }: { onToast: (m: string) => void; onChange?: (s: CloudSummary) => void }) {
  const [sum, setSumState] = useState<CloudSummary | null>(null);
  const setSum = (s: CloudSummary) => {
    setSumState(s);
    onChange?.(s);
  };
  const [preset, setPreset] = useState<string>('deepseek');
  const [key, setKey] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  useEffect(() => {
    api.cloudSummary().then(setSum, (e) => onToast(String(e)));
  }, []);
  const connect = async () => {
    setBusy(true);
    setMsg(null);
    try {
      const r = await api.cloudConnect(preset, key.trim());
      if (r.ok) {
        setKey('');
        setSum(r.summary ?? (await api.cloudSummary()));
        setMsg({ ok: true, text: t('cloud.connected', { ms: String(r.ms ?? '') }) });
      } else {
        setMsg({ ok: false, text: t(`cloud.error.${r.code ?? 'other'}`, { error: r.error ?? '' }) });
      }
    } catch (e) {
      setMsg({ ok: false, text: String(e) });
    }
    setBusy(false);
  };
  const route = sum?.routes?.polish;
  return (
    <section className="kv" data-testid="settings-cloud">
      <p className="dim small">{t('cloud.lead')}</p>
      {sum?.services.map((s) => (
        <div key={s.id}>
          <span>{t(`cloud.preset.${s.preset}`)}</span>
          <span className={s.has_key ? 'ok' : 'warn'}>{t(s.has_key ? 'cloud.key.saved' : 'cloud.key.missing')}</span>
          <button className="link" onClick={async () => setSum(await api.cloudDisconnect(s.id))}>{t('cloud.remove')}</button>
        </div>
      ))}
      <div>
        <span>{t('cloud.add')}</span>
        <select value={preset} onChange={(e) => setPreset(e.target.value)}>
          {OLD_PRESETS.map((p) => (
            <option key={p.id} value={p.id}>{t(`cloud.preset.${p.id}`)}</option>
          ))}
        </select>
        <input type="password" autoComplete="off" spellCheck={false} placeholder={t('cloud.key.placeholder')} value={key} onChange={(e) => setKey(e.target.value)}
          onKeyDown={(e) => e.key === 'Enter' && key.trim() && !busy && connect()} />
        <button className="primary" disabled={!key.trim() || busy} onClick={connect}>{busy ? t('cloud.testing') : t('cloud.connect')}</button>
        <button className="link" onClick={() => api.openUrl(OLD_PRESETS.find((p) => p.id === preset)!.page)}>{t('cloud.get_key')}</button>
      </div>
      {msg && <p className={msg.ok ? 'ok' : 'warn'}>{msg.text}</p>}
      <div>
        <span>{t('cloud.polish')}</span>
        <span>{route ? `${route.model} · ${t(`cloud.preset.${sum?.services.find((s) => s.id === route.service)?.preset ?? 'custom'}`)}` : t('cloud.polish.none')}</span>
      </div>
    </section>
  );
}

