// The first-run Welcome on Windows / Linux (the Mac's Onboarding/Onboarding.swift; onboarding.rs): a view over the
// whole main window, shown once (config app.onboarded) and again from Settings → General. Four steps on Windows,
// every one skippable:
//   1. keys — the keyboard (KeyboardStep.tsx): the website's six keys, drawn with the user's own shortcuts. Press the
//      real dictation key and the drawn one goes down; where this PC can already recognise speech the words land in the
//      page's field, elsewhere the page only says what the key does. Another shortcut shows what that key does, and does
//      nothing else here. Which features are on isn't asked: all are, and Settings → General turns them off;
//   2. dictation — the key (right Alt; a "press it" check from the hook's own events) and the microphone (the
//      default input, Windows' privacy switches, Open Settings… while they are off);
//   3. speech model — the recommended model and its one download (never started unasked), the cloud model as an optional
//      row (Add… opens Settings' Add Cloud Model);
//   4. try — the keyboard again, now with what is still missing said in its headline and the footer's primary as the fix,
//      or how far the model has come. A take that landed (here or on the first step) turns the headline into "all set"
//      and the line under it into the double tap that sends. "Open Blurt at login" is the footer's checkbox; Done applies it.
// With Dictation off, and on Linux (whose dictation asks for what it needs at the first take), the first step is the whole
// assistant: its primary is Done.
// The window is the assistant (mainwin.rs welcome_window: 960×600, as the Mac's is a window of its own): the keyboard steps
// are all stage (--stage-*, the website's yellow, its night in dark), the two between have Peep on a panel of it and one
// scroll region (the step's rows) at any scale.
// Footer (as on the Mac): the step dots, one quiet way past (Skip Setup; Not Now while the step's own action is still to
// do), Back, and one primary — that action, else Next / Done.
import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { Icon, Mascot, type IconName } from '@blurt/icons';
import { api, listen, type CloudSummary, type HotkeyRow, type LoginItem, type MicState, type Onboarding } from '../api';
import { i18n, t } from '../i18n';
import { comboLabel, keyInText } from '../util';
import { dictationKey, KEYS } from '../dictkey';
import { Popup, S } from '../settings/kit';
import { drawnKeys } from '../home';
import { keysOf } from '@blurt/ui';
import { KeyboardStep } from './KeyboardStep';
import { useOff } from './useCapabilities';
import { AddCloudModel, dictateInCloud, presetName, dictateOn, speechOffers, useCurated } from './DictationSettings';
import { mb, ModelProgress, useDictationModels } from './ModelDownload';

export type StepId = 'keys' | 'dictation' | 'models' | 'try';

/** The steps this PC gets: dictation's three only where they set it up (Windows) and it is on. */
export function stepsFor(dictation: boolean): StepId[] {
  return dictation ? ['keys', 'dictation', 'models', 'try'] : ['keys'];
}

function Row({ icon, title, detail, first, children, testid, muted }: { icon: IconName; title: string; detail?: ReactNode; first?: boolean; children?: ReactNode; testid?: string; muted?: boolean }) {
  return (
    <div className={`wl-row${first ? ' first' : ''}${muted ? ' muted' : ''}`} data-testid={testid}>
      <span className="wl-glyph"><Icon name={icon} size={18} /></span>
      <span className="wl-txt">
        <span className="wl-title">{title}</span>
        {detail && <span className="wl-detail">{detail}</span>}
      </span>
      {children && <span className="wl-trail">{children}</span>}
    </div>
  );
}

/** The filled check-circle the Mac's rows end in ("Allowed", "Done", "Ready"), in the ok colour. */
export function OkMark({ size = 14 }: { size?: number }) {
  return (
    <svg className="wl-okmark" width={size} height={size} viewBox="0 0 16 16" aria-hidden>
      <circle cx="8" cy="8" r="7.5" fill="currentColor" />
      <path d="M4.6 8.3 7 10.6l4.4-4.9" fill="none" stroke="var(--raise, #fff)" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

/** A row's status at its trailing edge: a mark and a word (the Mac's StatusLabel). */
function State({ tone, text, title }: { tone: 'good' | 'warn' | 'busy' | 'wait'; text: string; title?: string }) {
  return (
    <span className={`wl-state ${tone}`} title={title}>
      {tone === 'busy' ? <span className="wl-spin" aria-hidden /> : tone === 'good' ? <OkMark /> : tone === 'warn' ? <Icon name="warning" size={14} /> : null}
      {text}
    </span>
  );
}

function Notice({ tone, title, detail, children }: { tone: 'good' | 'warn' | 'busy' | 'err'; title: string; detail?: string; children?: ReactNode }) {
  return (
    <div className={`wl-notice ${tone}`} role={tone === 'err' ? 'alert' : undefined}>
      {/* the colour is on the mark, never on the words (system.md: the signal carries the colour) */}
      {(tone === 'warn' || tone === 'err') && <span className="wl-nmark"><Icon name="warning" size={18} /></span>}
      <span className="wl-ntitle">{tone === 'busy' && <span className="wl-spin" aria-hidden />}{title}</span>
      {detail && <span className="wl-detail">{detail}</span>}
      {children}
    </div>
  );
}

interface Props {
  onb: Onboarding;
  /** the first run (shown by itself): the step is kept for a quit, "Open at login" starts on */
  firstRun: boolean;
  onDone: () => void;
  onToast: (m: string) => void;
  /** leave the assistant for a Settings pane (it comes back at its step next launch while setup isn't done) */
  onSettings?: (pane: string) => void;
}

export function Welcome({ onb: initial, firstRun, onDone, onToast, onSettings }: Props) {
  const [onb, setOnb] = useState(initial);
  const { off } = useOff();
  // dictation's three steps only while they set it up here and it is switched on
  const steps = stepsFor(onb.dictation.available && !off.has('dictation'));
  const [ixRaw, setIx] = useState(() => Math.min(firstRun ? initial.step : 0, stepsFor(initial.dictation.available && !(initial.off ?? []).includes('dictation')).length - 1));
  const ix = Math.min(ixRaw, steps.length - 1);
  const step = steps[ix];
  const last = ix === steps.length - 1;
  const [hotkeys, setHotkeys] = useState<HotkeyRow[]>([]);
  const [doubleTap, setDoubleTap] = useState(true);
  const [heard, setHeard] = useState(false);
  const [keyDown, setKeyDown] = useState(false);
  const [mic, setMic] = useState<MicState | null>(null);
  const [cloud, setCloud] = useState<CloudSummary | null>(null);
  const [cloudOpen, setCloudOpen] = useState(false);
  // cloud recognition (windows-models.md §Cloud recognition on a weak PC): the sheet for a speech service, open
  const [speechOpen, setSpeechOpen] = useState(false);
  const curated = useCurated();
  const [login, setLogin] = useState<LoginItem | null>(null);
  const [openAtLogin, setOpenAtLogin] = useState(true);
  const [waited, setWaited] = useState(false);
  const [retrying, setRetrying] = useState(false);
  /** the speech tools (uv) coming down: MB so far / in all (setup.rs; total 0 = not known) */
  const [uvProg, setUvProg] = useState<{ done: number; total: number } | null>(null);
  const { models, err, dl, failed, room, load, download } = useDictationModels();
  const win = onb.dictation.available;
  /** the key went down with the page's field in front: a paste after it is the first dictation */
  const pressedHere = useRef(false);
  const hearsHere = useRef(false);

  const refresh = useCallback(() => api.onboarding().then(setOnb, () => {}), []);
  const readMic = useCallback(() => (win ? api.mic().then(setMic, () => {}) : Promise.resolve()), [win]);

  // the window is the assistant's size while it shows, the user's own frame after
  useEffect(() => {
    api.welcomeWindow(true).catch(() => {});
    return () => void api.welcomeWindow(false).catch(() => {});
  }, []);

  useEffect(() => {
    api.settings().then((s) => (setHotkeys(s.hotkeys), setDoubleTap(s.config.record?.dictation?.double_tap_send !== false)), () => {});
    api.loginItem().then((l) => {
      setLogin(l);
      // the first time: on (dictation needs Blurt running); opened again later: as it is now
      setOpenAtLogin(firstRun ? true : l.enabled);
    }, () => {});
    api.cloudSummary().then(setCloud, () => {});
    readMic();
    const t0 = setTimeout(() => setWaited(true), 60_000);
    const offs = [
      listen<{ down: boolean }>('dictation://key', (p) => {
        setKeyDown(p.down);
        if (p.down) setHeard(true);
        if (p.down && hearsHere.current) pressedHere.current = true;
      }),
      // Linux: GNOME binds the shortcuts, dictation's too, after the window opened or once its question is answered
      listen<HotkeyRow[]>('hotkeys://changed', (rows) => {
        setHotkeys(rows);
        refresh();
      }),
      // uv arrived (or failed): the step follows, and the models are read again
      listen<{ step: string; state: string; done_mb?: number; total_mb?: number }>('setup', (p) => {
        if (p.step !== 'uv') return;
        if (p.state === 'running' && p.done_mb != null) return setUvProg({ done: p.done_mb, total: p.total_mb ?? 0 });
        setUvProg(null);
        if (p.state !== 'running') setRetrying(false);
        refresh();
        if (p.state === 'done') load();
      }),
    ];
    // back from Windows Settings: read the switches again
    const onFocus = () => readMic();
    window.addEventListener('focus', onFocus);
    return () => {
      clearTimeout(t0);
      offs.forEach((o) => o());
      window.removeEventListener('focus', onFocus);
    };
  }, []);

  useEffect(() => {
    if (firstRun) api.onboardingStep(ix).catch(() => {});
  }, [ix]);

  // ---- the speech model
  const rec = models?.models.find((m) => m.id === models.recommended) ?? null;
  type MS = 'tools' | 'tools_failed' | 'checking' | 'list_failed' | 'downloading' | 'installed' | 'failed' | 'waiting' | 'offer';
  const ms: MS = (() => {
    if (!onb.uv) return onb.uv_state === 'failed' && !retrying ? 'tools_failed' : 'tools';
    if (dl) return 'downloading';
    if (!models) return err ? 'list_failed' : 'checking';
    if (!rec || rec.installed) return 'installed';
    if (failed) return 'failed';
    if (onb.first_download_pending && !waited) return 'waiting';
    return 'offer';
  })();
  const ready = ms === 'installed' || !!models?.ready;
  const micBlocked = !!mic?.supported && (!mic.device || mic.access === 'denied');
  const [tried, setTried] = useState(false);
  /** the keyboard steps: something can be said there, or the key only moves */
  const onKeys = step === 'keys' || step === 'try';
  const says = !(win && !off.has('dictation') && onb.dictation.enabled && !micBlocked && (tried || ready));
  hearsHere.current = onKeys && !says;
  const probe = step === 'dictation' || (onKeys && says);

  const key = dictationKey(onb.dictation);
  /** Linux without /dev/input: GNOME's shortcut dictates, whatever the settings say; null while it has none */
  const gnomeKey = onb.dictation.source === 'portal' ? onb.dictation.label ?? '' : null;

  // the key check on step 2, and the keyboard where nothing can hear yet: while this window has the focus the press only
  // moves the key — App.tsx sees [data-key-probe] and doesn't pass it on, so no take starts and the island stays out of
  // the way
  useEffect(() => {
    if (!probe) return;
    // (a combination, or GNOME's shortcut, is the system's: it doesn't come here, the engine says it was pressed)
    const codes = gnomeKey !== null ? [] : { right_option: ['AltRight'], either_option: ['AltRight', 'AltLeft'], right_control: ['ControlRight'] }[key as string] ?? [];
    const on = (e: KeyboardEvent) => {
      if (!codes.includes(e.code)) return;
      if ((e.target as HTMLElement | null)?.closest?.('.mw-menu')) return;
      const down = e.type === 'keydown';
      setKeyDown(down);
      if (down) setHeard(true);
    };
    // (let go of in another window, its release never comes here)
    const away = () => setKeyDown(false);
    window.addEventListener('keydown', on, true);
    window.addEventListener('keyup', on, true);
    window.addEventListener('blur', away);
    return () => {
      window.removeEventListener('keydown', on, true);
      window.removeEventListener('keyup', on, true);
      window.removeEventListener('blur', away);
    };
  }, [probe, key, gnomeKey]);
  // the same for what comes through onboarding.rs: a combination as the key, the other shortcuts
  useEffect(() => {
    const page = onKeys ? (says ? 'keys_say' : 'keys') : step === 'dictation' ? 'check' : null;
    api.onboardingPage(page).catch(() => {});
    return () => void api.onboardingPage(null).catch(() => {});
  }, [onKeys, says, step]);

  // the microphone while its step (or the last one) shows: the switches change in another window
  useEffect(() => {
    if (!win || (step !== 'dictation' && step !== 'try')) return;
    const h = setInterval(readMic, 2000);
    return () => clearInterval(h);
  }, [step, win]);

  // while the tools or setup's first download are still coming: look again now and then
  useEffect(() => {
    if (!win || !['tools', 'waiting', 'checking'].includes(ms)) return;
    const h = setInterval(() => {
      refresh();
      if (onb.uv) load();
    }, 3000);
    return () => clearInterval(h);
  }, [ms, win, onb.uv]);

  const setKey = async (key: string) => {
    try {
      const d = (await api.settings()).config.record?.dictation ?? {};
      await api.setSettings({ record: { dictation: { ...d, key } } });
    } catch (e) {
      onToast(String(e));
    }
    refresh();
  };

  const retrySetup = async () => {
    setRetrying(true);
    if (!(await api.onboardingRetrySetup().catch(() => false))) setRetrying(false);
    refresh();
  };

  // ---- try it
  const [text, setText] = useState('');
  const [sent, setSent] = useState(false);
  const pastedAt = useRef(0);
  const box = useRef<HTMLTextAreaElement>(null);

  const name = (k: string) => ({ right_option: t('dictation.key.right_alt'), either_option: t('dictation.key.either_alt'), right_control: t('dictation.key.right_ctrl') })[k] ?? comboLabel(k);
  /** "": nothing dictates yet, and no line names a key */
  const keyName = gnomeKey ?? name(key);
  const keyCaps = gnomeKey !== null ? keysOf(gnomeKey) : key === 'either_option' ? ['Alt'] : (KEYS as readonly string[]).includes(key) ? [keyName] : keysOf(keyName);
  const mode = ['auto', 'tap', 'hold'].includes(onb.dictation.mode) ? onb.dictation.mode : 'auto';

  type TryBlock = 'off' | 'mic' | 'checking' | 'downloading' | 'no_model' | 'installing' | 'tools' | null;
  const tryBlock: TryBlock = (() => {
    if (!win || tried) return null;
    if (!onb.dictation.enabled) return 'off';
    if (micBlocked) return 'mic';
    if (ready) return null;
    if (ms === 'checking') return 'checking';
    if (ms === 'downloading' || ms === 'waiting') return 'downloading';
    if (ms === 'offer' || ms === 'failed') return 'no_model';
    if (ms === 'tools') return 'installing';
    return 'tools';
  })();

  /** how much is still to be freed before the model fits, never rounded down (Blurt's own storage has nothing to free on a first run: no link to it then) */
  const short = (r: { need: number; free: number }) => t('welcome.try.no_space_detail', { size: mb(Math.ceil(Math.max(r.need - r.free, 1) / 102.4) * 102.4) });

  // ---- the step's own action, while it is still to do (nil: Next / Done is the primary)
  const action: { title: string; run: () => void; disabled?: boolean } | null = (() => {
    const openMic = { title: t('welcome.mic.open'), run: () => api.micSettings().catch((e) => onToast(String(e))) };
    if (step === 'dictation' && mic?.supported && mic.device && mic.access === 'denied') return openMic;
    if (step === 'models') {
      if (ms === 'tools_failed') return { title: t('welcome.models.retry'), run: retrySetup };
      if (ms === 'list_failed') return { title: t('welcome.models.retry'), run: () => load() };
      // Download / Try Again sit in the model's own row (the Mac's step 3): the footer stays Skip · Back · Next
    }
    if (step === 'try') {
      if (tryBlock === 'mic' && mic?.device) return openMic;
      if (tryBlock === 'no_model' && rec) return { title: ms === 'failed' ? t('welcome.models.retry') : t('welcome.models.download', { size: mb(rec.size_mb) }), run: () => download(rec.id) };
      if (tryBlock === 'tools') return { title: t('welcome.models.retry'), run: ms === 'list_failed' ? () => load() : retrySetup };
    }
    return null;
  })();

  const finish = async (done: boolean) => {
    try {
      await api.onboardingFinish(done && login?.supported ? openAtLogin : null);
    } catch (e) {
      onToast(String(e));
    }
    onDone();
  };
  const next = () => (last ? finish(true) : setIx(ix + 1));

  const heading = (() => {
    switch (step) {
      case 'dictation':
        // only what was checked: the key heard, the microphone allowed (not that speech was heard)
        return [t('welcome.dictation.title'), t(heard ? (mic?.device && mic.access !== 'denied' ? 'welcome.dictation.detail_done' : 'welcome.dictation.detail_key') : 'welcome.dictation.detail')];
      case 'models':
        return [t('welcome.models'), t(models?.selected_cloud ? 'welcome.models.detail_cloud' : 'welcome.models.detail')];
      default:
        return ['', '']; // the keyboard has its own (KeyboardStep)
    }
  })();

  // ---- steps
  /** a line with the key in it: "按一下右 Alt，", never "右 Alt ，" */
  const withKey = (k: string) => t(k, { key: keyInText(keyName, i18n().lang) }).replace(/ (?=[，。])/g, '').trim();
  const drawn = drawnKeys(off, hotkeys, keyCaps);
  const keyboard = () => {
    const hold = mode === 'hold' ? '_hold' : '';
    const say = (k: string) => [withKey(`welcome.keys.${k}${hold}`), withKey(`welcome.keys.${k}${hold}.detail`)];
    const idle = { label: 'Blurt', line: withKey(`welcome.keys.screen${hold}`) };
    const block = step === 'try' ? tryBlock : null;
    let [title, detail] = says ? say('look') : say('say');
    // (Linux, opened again: nothing here can hear it, but it works everywhere else already)
    if (says && !win && !firstRun) detail = withKey(`welcome.keys.look_again${hold}.detail`);
    // (GNOME has no key for it, or not yet: what it does, as the page says it of the other keys)
    if (!keyName) [title, detail] = [t('home.key.dictation'), S('speech.purpose.dictation.detail')];
    // (its key does nothing yet: the small screen doesn't ask for it)
    let screen = says ? { label: '', line: 'Blurt' } : idle;
    const hints: string[] = [];
    if (block) {
      [title, detail] = blocked(block);
      screen = block === 'downloading' ? { label: t('welcome.keys.downloading'), line: dl && dl.total_mb > 0 ? `${percent(dl)}%` : '…' } : { label: '', line: 'Blurt' };
    } else if (step === 'try' && tried) {
      [title, detail] = [t('welcome.keys.done'), withKey(`welcome.keys.done${hold}.detail`)];
      // the double tap that sends: said here, before it surprises in a chat
      if (doubleTap) hints.push(sent ? withKey('welcome.try.sent') : withKey('welcome.try.send_next'));
    }
    // Windows' one fact the Mac has no need to say: closing the window leaves Blurt in the tray
    const foot = win && last ? t('welcome.tray') : null;
    return (
      <KeyboardStep key={step} title={title} detail={detail} hints={hints} blocked={!!block} screen={screen} keys={drawn} down={keyDown} says={says} ready={tried || !firstRun} later={ix < steps.indexOf('models')} foot={foot}
        canTranslate={canTranslate} onPress={(d) => api.onboardingDictationKey(d).catch(() => {})}
        field={says ? null : {
          value: text, box, onChange: setText,
          onPaste: () => {
            // dictation types by pasting: a paste after the key was pressed here is the first dictation
            if (pressedHere.current) setTried(true);
            pastedAt.current = Date.now();
          },
          onEnter: (e) => {
            // the double tap presses Return right after its paste: that is the send
            if (tried && Date.now() - pastedAt.current < 2000) {
              e.preventDefault();
              setSent(true);
            }
          },
        }}>
        {block === 'no_model' && room && !firstRun && onSettings && <button type="button" className="wl-link" onClick={() => onSettings('storage')}>{t('models.show_storage')}</button>}
        {block === 'downloading' && dl && <div className="ks-field"><ModelProgress dl={dl} total={modelSize} wide /></div>}
      </KeyboardStep>
    );
  };

  const micRow = (first = false) => {
    // the row says what the microphone is for (the Mac's); the device is the status's tooltip
    const detail = !mic || (mic.device && mic.access !== 'denied') ? t('welcome.mic.why') : !mic.device ? t('welcome.mic.none_detail') : t('welcome.mic.denied_detail');
    return (
      <Row icon="mic" title={t('welcome.mic.title')} detail={detail} first={first} testid="welcome-mic">
        {!mic ? <State tone="busy" text={t('welcome.models.checking')} />
          : !mic.device ? <State tone="warn" text={t('welcome.mic.none')} />
          : mic.access === 'denied' ? <><State tone="warn" text={t('welcome.mic.denied')} /><button onClick={() => api.micSettings().catch((e) => onToast(String(e)))}>{t('welcome.mic.open')}</button></>
          : <State tone="good" text={t(mic.access === 'allowed' ? 'welcome.mic.allowed' : 'welcome.mic.found')} title={mic.device} />}
      </Row>
    );
  };

  const dictation = (
    <div className="wl-rows">
      <Row icon="text-cursor" first title={t('welcome.key.title')} detail={t(`welcome.gesture.${mode}`)} testid="welcome-key">
        {/* the key, chosen here (the Mac's ChoicePopup on this step); one of the user's own is recorded in Settings */}
        <Popup label={t('welcome.key.title')} value={key}
          choices={[...KEYS, ...((KEYS as readonly string[]).includes(key) ? [] : [key])].map((k) => [k, name(k)] as [string, string])}
          hints={[undefined, t('welcome.key.either_hint')]} onChange={setKey} />
      </Row>
      {/* the check: a row of its own (the Mac's "Fn key in macOS" row), its status at the trailing edge */}
      <div className={`wl-rowwrap${keyDown ? ' down' : ''}`} data-testid="welcome-press">
        <Row icon="keyboard" title={t('welcome.key.try')} detail={t('welcome.key.press', { key: keyName })}>
          {heard ? <State tone="good" text={t('welcome.key.heard')} /> : <State tone="wait" text={t('welcome.key.waiting')} />}
        </Row>
      </div>
      <h3 className="wl-head">{t('welcome.permissions')}</h3>
      {micRow(true)}
      <p className="wl-note">{t('welcome.permissions.none_else')}</p>
    </div>
  );

  // one size for one download: what the Download button promised, never a second figure
  const modelSize = Math.max(rec?.size_mb ?? 0, dl?.total_mb ?? 0);
  const percent = (d: { done_mb: number; total_mb: number; installing?: number }) => d.installing ?? Math.min(99, Math.floor((d.done_mb / Math.max(d.total_mb, modelSize)) * 100));
  // the row's trailing column says where it stands: Ready, the Download button, a spinner while it comes down
  const modelTrail = () => {
    if (!rec) return null;
    if (dl) return <State tone="busy" text={dl.total_mb > 0 ? `${percent(dl)}%` : t('dictation.model.starting')} />;
    if (ms === 'installed') return <State tone="good" text={t('welcome.models.ready_short')} />;
    if (ms === 'waiting') return <State tone="busy" text={t('welcome.models.starting')} />;
    if (ms === 'failed') return <button onClick={() => download(rec.id)}>{t('welcome.models.retry')}</button>;
    // dictation runs in the cloud now: the download stays offered, no longer the step's main button
    if (ms === 'offer') return <button className={models?.selected_cloud ? '' : 'primary'} onClick={() => download(rec.id)}>{t('welcome.models.download', { size: mb(rec.size_mb) })}</button>;
    // dictation works on another model already: the recommended one is the upgrade, its own button
    if (models?.ready) return <button onClick={() => download(rec.id)}>{t('welcome.models.download', { size: mb(rec.size_mb) })}</button>;
    return null;
  };
  // (a service that only hears speech doesn't polish or translate)
  const cloudRoute = cloud?.routes?.translate ?? cloud?.routes?.polish;
  const cloudOn = cloudRoute && cloud?.services.find((s) => s.id === cloudRoute.service && s.has_key);
  /** screen text is translated by a cloud model (screen_text/flow.rs: the translate job, else polish's) */
  const canTranslate = !!(cloud?.routes?.translate ?? cloud?.routes?.polish);
  // cloud recognition: offered beside the download (no download, more accurate; the recording goes to the service),
  // first on a weak PC; chosen only here or in Settings — never switched on by itself
  const offers = models?.cloud_allowed === false ? [] : speechOffers(curated);
  const speechOn = offers.find((o) => cloud?.services.some((s) => s.has_key && s.preset === o.service));
  const cloudRecName = models?.selected_cloud ? models.models.find((m) => m.id === models.selected)?.name : null;
  const useCloudRec = async () => {
    if (speechOn) {
      await dictateInCloud(speechOn.service, speechOn.model).catch(() => {});
      load();
    } else setSpeechOpen(true);
  };

  const models_ = (
    <div className="wl-rows">
      {ms === 'tools' && (
        <Notice tone="busy" title={t('welcome.tools.title')} detail={t('welcome.tools.detail')}>
          {uvProg && (
            <span className="mprog" data-testid="uv-progress">
              <progress max={uvProg.total > 0 ? uvProg.total : undefined} value={uvProg.total > 0 ? Math.min(uvProg.done, uvProg.total) : undefined} />
              <span className="dim small">
                {uvProg.total > 0 ? t('dictation.model.progress', { done: mb(uvProg.done), total: mb(uvProg.total) }) : mb(uvProg.done)}
              </span>
            </span>
          )}
        </Notice>
      )}
      {(ms === 'tools_failed' || ms === 'list_failed') && <Notice tone="err" title={t('welcome.tools.failed')} detail={t('welcome.tools.failed_detail')} />}
      {ms === 'checking' && <Notice tone="busy" title={t('welcome.models.checking')} />}
      {/* one divided list, no section labels (the Mac's step 3): dictation's model, then the optional cloud model */}
      {rec && (
        <Row icon="text-cursor" first title={t('welcome.models.kind')} detail={rec.name} testid="welcome-model">
          {modelTrail()}
        </Row>
      )}
      {rec && !models?.selected_cloud && (dl || ms === 'failed' || ms === 'offer') && (
        <div className="wl-status" data-testid="welcome-model-status">
          {dl ? (
            <>
              <ModelProgress dl={dl} total={modelSize} wide onStop={() => api.modelDownloadCancel().catch(() => {})} />
              <span className="dim small">{t('welcome.models.background')}</span>
            </>
          ) : ms === 'failed' && room ? (
            // not enough space: nothing started — how much is needed and free, and where to make room
            <span className="warn small" data-testid="welcome-model-room">
              {short(room)}
              {!firstRun && onSettings && <> · <button type="button" className="wl-link" onClick={() => onSettings('storage')}>{t('models.show_storage')}</button></>}
            </span>
          ) : ms === 'failed' ? (
            <span className="warn small">{t('welcome.models.failed')}</span>
          ) : (
            // its size and the free space before anything starts (the founder, 2026-11-21)
            <span className="dim small">
              {models?.free_mb != null ? t('welcome.models.needed_free', { free: mb(models.free_mb) }) : t('welcome.models.needed')}
            </span>
          )}
        </div>
      )}
      {win && models && offers.length > 0 && (
        <Row icon="waveform" title={t('welcome.cloudrec.title')} testid="welcome-cloudrec"
          detail={cloudRecName ? t('welcome.cloudrec.on', { name: cloudRecName })
            : models.weak ? t('welcome.cloudrec.detail_weak')
            : t('welcome.cloudrec.detail', { size: mb(rec?.size_mb ?? 0) })}>
          {cloudRecName
            ? <button onClick={() => api.dictationUse(null).then(load, () => {})}>{t('welcome.cloudrec.local')}</button>
            : <button onClick={useCloudRec}>{t('welcome.cloudrec.use')}</button>}
        </Row>
      )}
      {speechOpen && <AddCloudModel row="dictation" connected={cloud} onClose={() => setSpeechOpen(false)}
        onDone={async (a) => {
          setCloud(a.summary);
          setSpeechOpen(false);
          if (a.recognizer) await dictateOn(a.recognizer).catch(() => {});
          load();
        }} />}
      <Row icon="cloud" first={!rec} title={t('welcome.cloud.title')}
        detail={cloudOn ? t('welcome.cloud.on', { name: presetName(cloudOn.preset) }) : t('welcome.cloud.detail')}
        testid="welcome-cloud">
        <button onClick={() => setCloudOpen(true)}>
          {t(cloudOn ? 'welcome.cloud.change' : 'welcome.cloud.add')}
        </button>
      </Row>
      {cloudOpen && <AddCloudModel connected={cloud} onClose={() => setCloudOpen(false)} onDone={(a) => {
        setCloud(a.summary);
        setCloudOpen(false);
        // it is for speech too: dictation is what this step sets up
        if (a.recognizer) dictateOn(a.recognizer).then(load, () => {});
      }} />}
      <p className="wl-foot pin">{t('welcome.models.later')}</p>
    </div>
  );

  const blocked = (b: NonNullable<TryBlock>): [string, string] => {
    switch (b) {
      case 'off':
        return [t('welcome.try.off'), t('welcome.try.off_detail')];
      case 'mic':
        return [t(mic?.device ? 'welcome.try.mic_off' : 'welcome.try.no_mic'), t(mic?.device ? 'welcome.mic.denied_detail' : 'welcome.mic.none_detail')];
      case 'checking':
        return [t('welcome.models.checking'), ''];
      case 'installing':
        return [t('welcome.tools.title'), t('welcome.try.installing_detail')];
      case 'downloading':
        return [t('welcome.try.downloading'), t('welcome.try.downloading_detail')];
      case 'no_model':
        if (room) return [t('welcome.try.no_space'), short(room)];
        return [t('welcome.try.no_model'), t(ms === 'failed' ? 'welcome.models.failed' : 'welcome.try.no_model_detail')];
      default:
        return [t('welcome.tools.failed'), t('welcome.tools.failed_detail')];
    }
  };

  const footer = (
    <footer className="wl-footer">
      {steps.length > 1 && (
        <span className="wl-dots" role="img" aria-label={t('welcome.step_of', { n: ix + 1, total: steps.length })}>
          {steps.map((s, i) => <span key={s} className={i === ix ? 'on' : ''} />)}
        </span>
      )}
      {last && login?.supported && (
        <label className="wl-login" title={t(win ? 'welcome.login.detail' : 'welcome.login.detail_plain')} data-testid="welcome-login">
          <input type="checkbox" checked={openAtLogin} onChange={(e) => setOpenAtLogin(e.target.checked)} />{t('welcome.login')}
        </label>
      )}
      {/* one quiet way past, on the left with the dots; the right keeps Back and the one primary */}
      {action ? <button className="link" onClick={next}>{t('welcome.not_now')}</button>
        : !last && <button className="link" onClick={() => finish(false)} data-testid="welcome-skip">{t('welcome.skip')}</button>}
      <span className="grow" />
      {ix > 0 && <button onClick={() => setIx(ix - 1)}>{t('welcome.back')}</button>}
      {action ? (
        <button className="primary" onClick={action.run} disabled={action.disabled}>{action.title}</button>
      ) : (
        // (the model's Download is this step's main button while it is offered)
        <button className={step === 'models' && ms === 'offer' && !models?.selected_cloud ? '' : 'primary'} onClick={next} data-testid="welcome-next">{t(last ? 'welcome.done' : 'welcome.next')}</button>
      )}
    </footer>
  );

  return (
    <div className={`wl-root${onKeys ? ' on-stage' : ''}`} data-testid="welcome" data-step={step} data-key-probe={probe ? '' : undefined}>
      <div className="wl-panel" role="dialog" aria-modal="true" aria-labelledby="wl-heading">
        {onKeys ? (
          <div className="wl-main">{keyboard()}{footer}</div>
        ) : (
          <>
            <div className="wl-hero" aria-hidden>
              {/* Peep says hello, then idles */}
              <Mascot key="hello" clip="hello" then="idle" size={108} />
            </div>
            <div className="wl-main">
              <header className="wl-header">
                <h1 id="wl-heading" className="wl-h1">{heading[0]}</h1>
                <p className="dim">{heading[1]}</p>
              </header>
              <div className="wl-body">{step === 'dictation' ? dictation : models_}</div>
              {footer}
            </div>
          </>
        )}
      </div>
    </div>
  );
}
