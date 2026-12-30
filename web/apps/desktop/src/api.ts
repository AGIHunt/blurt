// Typed wrappers for the Rust commands (names fixed by the v0.7 contract, apps/desktop/src-tauri/src/lib.rs). Outside
// Tauri (vite dev in a browser, unit tests) calls go to ./mock so the UI can be worked on without the app.

import { invoke as tauriInvoke, convertFileSrc } from '@tauri-apps/api/core';
import { listen as tauriListen } from '@tauri-apps/api/event';
import type { Action, State } from '@blurt/ui';
import type { Transfer } from './viewer/files';
import { mockInvoke, mockListen } from './mock';
import type { CardRef } from './drops';
import type { RecordingInfo } from './recordings';
import type { UsedApp } from './appstyles';
import { notePlatform } from './reveal';

export const inTauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;

export function invoke<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  return inTauri ? tauriInvoke<T>(cmd, args) : mockInvoke<T>(cmd, args);
}

export function listen<T>(event: string, cb: (payload: T) => void): () => void {
  if (!inTauri) return mockListen(event, cb as (p: unknown) => void);
  let off: (() => void) | null = null;
  let dead = false;
  tauriListen<T>(event, (e) => cb(e.payload)).then((u) => (dead ? u() : (off = u)));
  return () => {
    dead = true;
    off?.();
  };
}

export function fileSrc(abs: string | null | undefined): string {
  if (!abs) return '';
  if (inTauri) return convertFileSrc(abs);
  if (abs.startsWith('data:')) return abs;
  // browser preview: a neutral placeholder instead of the frame
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="640" height="400"><rect width="640" height="400" fill="#8884"/></svg>`;
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}

// ---- rows

/** ItemRow v3 (K1; one K3 `state`) + what the list shows besides. Times are epoch seconds. */
/** A row of Settings → Agents → Dragging Cards → Edit… (card_drop.rs drop_rows): an agent whose app gets the
 *  picture's path and the note; `ids` are its programs' stems ("cursor"); `custom`: one the user added. */
export interface AgentApp {
  id: string;
  name: string;
  ids: string[];
  drop: 'composer' | 'terminal';
  on: boolean;
  custom: boolean;
}

/** `agents.py manual`: what any other agent needs, by hand. */
export interface AgentManual {
  skill: string;
  skill_ok: boolean;
  server: string;
  command: string;
  args: string[];
  mcp_json: string;
  prompt: string;
}

/** items.py attach's answer: what the item had (the Undo puts it back) and what was added */
export interface AttachResult {
  before?: unknown;
  added?: { frames?: string[]; attachments?: string[]; details?: string };
}

export interface ItemRow {
  uid: string;
  project_id: string;
  project_name: string;
  project_key: string;
  session_id: string | null;
  session_dir: string | null;
  path: string;
  item_id: string;
  kind: string;
  title: string;
  state: State;
  work_to: 'session' | 'external' | null;
  work_agent: string | null;
  severity: string | null;
  primary_frame: string | null;
  created: number;
  updated: number;
  snippet: string | null;
  suggested_project: string | null;
  suggested_confidence: number | null;
  project_by: string | null;
  quote: string;
  frame_count: number;
}

export interface ItemQuery {
  query?: string;
  kind?: string[];
  /** K3 states; none = everything but discarded */
  state?: State[];
  severity?: string[];
  /** project id, its path, or "inbox" */
  project?: string;
  session?: string;
  sort?: 'updated' | 'created' | 't_start' | 'title' | 'id' | 'kind' | 'state' | 'project';
  /** the sort's direction; none = the key's own (newest first for dates, A to Z for the rest) */
  ascending?: boolean;
  limit?: number;
  offset?: number;
}

export interface ProjectRow {
  id: string;
  name: string;
  key: string;
  slug: string;
  path: string;
  store: string;
  kind: 'repo' | 'folder' | 'inbox';
  exists: boolean;
  description?: string;
  pinned?: boolean;
  last_used?: string;
  /** K3 counts over items that aren't discarded: open = new … in progress; inbox = new + to verify */
  items: number;
  open_items: number;
  inbox: number;
  new: number;
  to_verify: number;
}

export interface ProjectList {
  current: string; // "auto" | id
  projects: ProjectRow[];
  inbox: ProjectRow;
}

/** A capture session ("batch"), from index.db. */
export interface BatchRow {
  id: string;
  project_id: string;
  project_name: string;
  project_key: string;
  project_path: string;
  dir: string;
  mode: 'video' | 'shots' | 'voice';
  title: string | null;
  created: number | null;
  duration: number | null;
  shot_count: number;
  item_count: number;
  /** its items still new */
  new_count: number;
  processed: number;
  processing: number;
  reviewed: number;
}

/** index_summary (K3 groups): inbox = "needs you" = new + to verify; active = handed off + in progress. */
export interface Summary {
  missing: boolean;
  items: number;
  inbox: number;
  new: number;
  to_verify: number;
  active: number;
  open: number;
  unassigned: number;
  batches: number;
  /** the In Progress place: handed off + in progress + to verify (older builds: absent) */
  progress?: number;
  discarded?: number;
}

export interface JobStep {
  id: string;
  state: 'pending' | 'running' | 'done' | 'failed' | 'skipped';
  progress?: number | null;
}

/** K4 job, effective state. */
export interface Job {
  id: string;
  type: 'record' | 'snap' | 'voice' | 'process' | 'route';
  state: 'queued' | 'running' | 'done' | 'failed' | 'cancelled';
  project: string | null;
  session: string | null;
  title: string | null;
  items: string[];
  steps: JobStep[];
  progress: number | null;
  created: string;
  started: string | null;
  ended: string | null;
  error: { code: string; message: string } | null;
  /** a failed organising still listed (a week, until Retry or Dismiss: the Mac's JobFailures) */
  waiting?: boolean;
  dismissed?: boolean;
  /** its output (Show Log) */
  log?: string;
}

/** `agents.py models ID` */
export interface AgentModels {
  id: string;
  models: { id: string; name: string; description: string; cheap: boolean }[];
  cheapest: string | null;
  cli_default: string | null;
  efforts: string[];
}

export interface AppStatus {
  version: string;
  os: string;
  platform: 'win' | 'gnome' | 'mac';
  wayland: boolean;
  lang: string;
  blurt_home: string;
  inbox_store: string;
  handoff_dir: string;
  index_ready: boolean;
  scripts: string | null;
  uv: string | null;
  capture: { recording: boolean; paused: boolean; session: string | null; voice: unknown };
  hotkey_mode: string;
  start_view?: string | null;
  /** what this build has: dictation (Windows, Linux), Copy Text from Screen (Windows) */
  features?: { dictation: boolean; screen_text: boolean };
  /** the dictation key the GNOME portal bound ("Menu"), when the keyboard can't be read directly */
  dictation_key?: string | null;
  /** hook (Windows) · evdev (Linux, the input group) · portal (Linux, one GNOME shortcut) */
  dictation_keys?: 'hook' | 'evdev' | 'portal';
  /** the key that cancels a dictation and the countdown ("Esc"); null: the desktop has none for it (GNOME, not added) */
  esc?: string | null;
  /** …or GNOME can be asked for it (not where the package has no desktop file for that: the rpm, the AppImage) */
  esc_offered?: boolean;
}

/** What Settings shows for this build: older backends had no `features`, and only Windows had dictation then. */
export function builds(s: AppStatus) {
  const win = s.platform === 'win';
  return {
    dictation: s.features?.dictation ?? win,
    screenText: s.features?.screen_text ?? win,
    /** the dictation key is one GNOME shortcut: no right / either Alt choice, no Esc or Shift / Ctrl taps in a take */
    portalKey: s.dictation_keys === 'portal' ? s.dictation_key ?? '' : null,
  };
}

export interface AgentInfo {
  id: string;
  name: string;
  path: string | null;
  state: string;
  why: string;
  fix: string;
  installed: boolean;
  version: string | null;
  login: 'ok' | 'logged_out' | 'unknown' | 'n/a';
  headless: boolean;
  interactive: string | null;
  /** the agent's own config folder, when it is there */
  home?: string | null;
  /** its app, when found */
  app?: string | null;
  found?: boolean;
  /** Blurt is set up in it (its skill folder / MCP config) */
  linked?: boolean;
  /** when its MCP client last started the blurt server (epoch s) */
  last_seen?: number | null;
  conn?: 'connected' | 'linked' | 'found' | 'missing';
  /** listed under "Use Blurt in your agent" */
  connect?: boolean;
  /** WorkBuddy's 国内版 / 国际版 */
  edition?: string;
  custom?: boolean;
}

export interface Detect {
  order: string[];
  pick: string | null;
  agents: AgentInfo[];
}

export interface HotkeyRow {
  action: string;
  spec: string;
  label: string;
  default: string;
  active: boolean;
  /** disabled: its capability is off (the key stays set, but isn't held) */
  /** portal: GNOME has it, with the keys in `label`; unbound: GNOME hasn't been told, or the user said no */
  result: 'ok' | 'off' | 'duplicate' | 'system' | 'common' | 'taken' | 'idle' | 'unsupported' | 'invalid' | 'portal' | 'unbound' | 'pending' | 'manual' | 'disabled';
  of?: string;
  name?: string;
  hint_url?: string;
}

export interface HotkeyResult {
  /** common: every app uses these keys (dictation's own keys only; `name`: capture.keys.std.<name>) */
  /** declined: the user said Cancel in GNOME's question, the old keys still work */
  result: 'ok' | 'duplicate' | 'system' | 'common' | 'taken' | 'invalid' | 'declined';
  /** duplicate: who has these keys, and the two can be swapped */
  action?: string;
  /** …or can't (this one has a key only GNOME can give, such as Menu) */
  of?: string;
  name?: string;
  spec?: string;
  label?: string;
  hint_url?: string;
}

export interface Settings {
  config: Record<string, any>;
  hotkeys: HotkeyRow[];
  hotkey_mode: string;
  wayland: boolean;
  export_targets: { id: string; name: string; configured: boolean; needs?: string }[];
  config_path: string;
}

export interface DictationModel {
  id: string;
  name: string;
  size_mb: number;
  installed: boolean;
  recommended: boolean;
}
export interface DictationModels {
  recommended: string;
  selected: string;
  ready: boolean;
  models: DictationModel[];
  downloading?: string | null;
  /** Model Studio's speech model under qwen3-asr-flash (asr.cloud["qwen3-asr-flash"].model); null: Qwen3-ASR Flash */
  dashscope_model?: string | null;
  /** dictation goes to a cloud service now */
  selected_cloud?: boolean;
  /** nothing here can hear a dictation and nothing was chosen, but this cloud model has its key: ask once */
  cloud_ask?: string | null;
  /** the jobs it would do: "dictation", "note", "batch", "live" */
  cloud_ask_jobs?: string[];
  /** the OpenAI-compatible service's address, when it is that one */
  cloud_ask_at?: string;
  /** a PC the CPU rules give the fast, less accurate model: cloud recognition is offered first */
  weak?: boolean;
  /** cloud recognition may be offered (Privacy: recognition not kept on this computer) */
  cloud_allowed?: boolean;
  /** free space where the models go (MB; null: unreadable): said beside the size before Download */
  free_mb?: number | null;
}
export interface ModelDownload {
  id: string;
  state: 'running' | 'done' | 'failed';
  done_mb: number;
  total_mb: number;
  /** it is all here, and this much of it is unpacked (per cent) */
  installing?: number;
  /** why it failed ("disk_full:<need MB>:<free MB>" when the disk filled up) */
  message?: string | null;
}
export interface CloudEdit {
  id: string;
  region?: string | null;
  baseUrl?: string | null;
  key: string;
}
export interface CloudSummary {
  /** record.cloud.services: `region` for a preset with two addresses, `base_url` / `name` for the user's own */
  services: { id: string; preset: string; has_key: boolean; region?: string; base_url?: string; name?: string; /** its Test has a model to ask */ can_test?: boolean }[];
  routes: Record<string, { service: string; model: string } | null>;
}

/** onboarding_get: the first-run Welcome (onboarding.rs) */
export interface Onboarding {
  needed: boolean;
  step: number;
  /** uv is there (the speech tools run through it) */
  uv: boolean;
  /** setup.rs's uv install as its events said */
  uv_state: 'running' | 'done' | 'failed' | null;
  /** setup.rs is still to start the first model download */
  first_download_pending: boolean;
  dictation: {
    available: boolean;
    key: string;
    mode: 'auto' | 'tap' | 'hold' | string;
    enabled: boolean;
    /** Linux: "portal": GNOME's shortcut is the key, named `label` once it is bound (as app_status's dictation_keys / dictation_key) */
    source?: string;
    label?: string | null;
  };
  /** the capabilities turned off (the first step's switches) */
  off?: string[];
}
export interface MicState {
  supported: boolean;
  device: string | null;
  access: 'allowed' | 'denied' | 'unknown';
}
export interface LoginItem {
  supported: boolean;
  enabled: boolean;
}

export interface AsrModel {
  id?: string;
  name?: string;
  backend?: string;
  installed?: boolean;
  size_mb?: number;
  languages?: string[] | string;
  [k: string]: unknown;
}

/** One dictation as `dictation_history` returns it: history.jsonl's entry (the Mac's DictationEntry keys, edits applied
 *  by dictation.py) plus where its recording is. */
export interface DictationEntry {
  id: string;
  /** ISO 8601, local offset */
  t: string;
  app: string | null;
  bundle: string | null;
  duration: number;
  /** what the speech model heard */
  raw: string;
  polished: string | null;
  /** what was typed (or copied): polished, or raw when polish was off or fell back */
  text: string;
  /** the user's correction (the page's Correct) */
  corrected?: string;
  model: string | null;
  fell_back: boolean;
  /** why polish fell back; "asr_failed:<code>" for a take that wasn't recognised */
  reason: string | null;
  insert: 'pasted' | 'copied' | 'none' | 'held' | string;
  /** relative to dictation/ ("audio/<id>.wav") */
  audio: string | null;
  /** the recording on disk, when it is still there (for playback and Retry) */
  audio_path?: string;
  asr_model?: string | null;
  /** the model a cloud recogniser ran, by the service's own id (asr_model is one for all of a service's) */
  asr_service_model?: string | null;
  language?: string;
  style?: string;
  terms_applied?: string[];
  item?: string | null;
  item_uid?: string | null;
  [k: string]: unknown;
}
/** Saved info (dictation/saved.rs): what is kept under a name */
export interface SavedItem {
  id: string;
  name: string;
  text: string;
}
/** `at`: where a removed one was (Undo puts it back there) */
export type SavedResult = { ok: true; at?: number | null; items: SavedItem[] } | { ok: false; code: 'name_taken' | 'empty' | 'unreadable' };

/** A word in $BLURT_HOME/dictation/vocabulary.json (dictation_vocab.py; the Mac's VocabTerm) */
export interface VocabTerm {
  term: string;
  /** active | suggested (learned once, waiting for the user) */
  state: string;
  /** manual | learned | project | default */
  source?: string;
  sounds_like?: string[];
  hits?: number;
  seen?: number;
  /** ISO 8601 */
  added?: string;
}
/** One result of Alt+Shift+C / Alt+Shift+T (screen_text/history.rs; the Mac's ScreenTextEntry). `time` epoch seconds;
 *  a translation's `text` is the translation and `source` what was on the screen. */
export interface ScreenTextEntry {
  id: string;
  time: number;
  translated: boolean;
  text: string;
  source?: string | null;
  /** the language asked for ("zh", "auto:zh|en") */
  target?: string | null;
  /** the app in front then */
  app?: string | null;
  /** pasted | unconfirmed | copied */
  outcome?: string | null;
}
/** The Text & Translation page's list, newest first; `days` record.screen_text.history_days (7, 30, -1 forever, 0 off). */
export interface ScreenTextHistory {
  entries: ScreenTextEntry[];
  days: number;
  count: number;
}

export interface DictationHistory {
  entries: DictationEntry[];
  retention_days: number;
  enabled: boolean;
  /** dictation's speech model is on this PC (null: not known yet) */
  ready: boolean | null;
  /** Retry runs here (Windows) */
  can_retry: boolean;
}
/** history.jsonl's edit lines, as `dictation_history_edit` takes them */
export type DictationEdit =
  | { op: 'delete'; ids: string[] }
  | { op: 'restore'; entries: DictationEntry[] }
  | { op: 'correct'; id: string; text: string | null }
  | { op: 'clear' };

export const api = {
  status: () =>
    invoke<AppStatus>('app_status').then((s) => {
      notePlatform(s.platform);
      return s;
    }),
  /** captures hanging under the island waiting for a project (the Inbox's notice; `cards://changed` {count}) */
  cardsWaiting: () => invoke<number>('cards_waiting'),
  /** the notice's Choose projects…: the island opens with every card down */
  revealCards: () => invoke<void>('cards_reveal'),
  items: (q: ItemQuery) => invoke<{ total: number; items: ItemRow[]; missing: boolean }>('index_query', { q }),
  item: (uid: string) => invoke<ItemRow | null>('index_item', { uid }),
  batches: (q: { project?: string; state?: string; limit?: number } = {}) => invoke<BatchRow[]>('index_sessions', { q }),
  /** the newest recordings with their folder's facts (recordings.rs); their state comes from the jobs (recordings.ts) */
  recordings: (limit = 40) => invoke<RecordingInfo[]>('recordings_list', { limit }),
  processSession: (dir: string) => invoke<void>('session_process', { dir }),
  jobDismiss: (id: string) => invoke<void>('job_dismiss', { id }),
  summary: () => invoke<Summary>('index_summary'),
  rescan: () => invoke<void>('index_rescan'),
  projects: () => invoke<ProjectList>('projects_list'),
  addProject: (path: string) => invoke<{ project: ProjectRow }>('projects_add', { path }),
  useProject: (id: string) => invoke('projects_use', { id }),
  setProject: (id: string, patch: Record<string, unknown>) => invoke('projects_set', { id, patch }),
  /** the user's order (the sidebar, dragged): these first — ⌘5–⌘9 follow it */
  orderProjects: (ids: string[]) => invoke('projects_order', { ids }),
  openFolder: () => invoke<void>('projects_open_folder', { makeCurrent: false }),
  /** Locate… a project whose folder is gone: only its own folder is taken (pick "same") */
  locateProject: (id: string, title: string, near: string) => invoke<{ pick: 'same' | 'other' | 'empty' | 'cancel' }>('projects_locate', { id, title, near }),
  /** the user's K3 action on items (keep, done, send back, discard, …); hand off goes through handoff */
  state: (uids: string[], action: Action, note?: string) => invoke('items_state', { uids, action, note }),
  move: (uids: string[], project: string) => invoke('items_move', { uids, project }),
  /** the K4 jobs; agent-session jobs an older Blurt left in the jobs folder are not shown */
  jobs: (active = false) => invoke<(Job | { type: 'agent' })[]>('jobs_list', { active }).then((js) => js.filter((j): j is Job => j.type !== 'agent')),
  /** `login` false: no sign-in probes (fast); `ids`: only these agents */
  detect: (o: { login?: boolean; ids?: string[]; fresh?: boolean } = {}) => invoke<Detect>('agents_detect', o),
  /** an agent can organise in the background now (the full detect, sign-in checked; cached for a while) */
  agentsReady: () => invoke<boolean>('agents_ready'),
  models: (agent: string) => invoke<AgentModels>('agents_models', { agent }),
  openPath: (path: string) => invoke<void>('open_path', { path }),
  /** a copy in the user's Downloads (the detail's ⤓); answers the file's name there */
  saveToDownloads: (path: string) => invoke<string>('save_to_downloads', { path }),
  handoff: (uids: string[], full: boolean) => invoke<{ id: string; path: string; text: string }>('handoff_create', { uids, full }),
  settings: () => invoke<Settings>('settings_get'),
  setSettings: (patch: Record<string, unknown>) => invoke<Record<string, any>>('settings_set', { patch }),
  setShortcut: (action: string, combo: string) => invoke<HotkeyResult>('shortcut_set', { action, combo }),
  /** a shortcut field records keys: Blurt's own hotkeys stand down meanwhile (the Mac's HotkeySettings) */
  /** Two shortcuts' keys exchanged in one question (GNOME). */
  swapShortcut: (action: string, combo: string, other: string) => invoke<HotkeyResult>('shortcut_swap', { action, combo, other }),
  /** GNOME's question about the shortcuts that aren't added, or about Esc alone. */
  askShortcuts: (what?: 'esc') => invoke<boolean>('shortcuts_ask', { what: what ?? null }),
  suspendShortcuts: (on: boolean) => invoke<void>('shortcuts_suspend', { on }),
  /** the main window as the setup assistant (its size, not resizable) while the Welcome shows */
  welcomeWindow: (on: boolean) => invoke<void>('welcome_window', { on }),
  /** every key back to its default, in one write */
  resetShortcuts: () => invoke<HotkeyRow[]>('shortcuts_reset'),
  asrModels: () => invoke<{ models: AsrModel[] }>('asr_models'),
  dictationModels: () => invoke<DictationModels>('dictation_models'),
  modelDownload: (id: string) => invoke<void>('model_download', { id }),
  cloudAskUse: (id: string, jobs: string[]) => invoke<void>('cloud_ask_use', { id, jobs }),
  dictationUse: (id: string | null) => invoke<void>('dictation_use', { id }),
  /** Linux: GNOME's screenshot question for Copy Text from Screen, asked with Blurt in front */
  screenTextAllow: () => invoke<{ ok: boolean; code?: string; error?: string }>('screen_text_allow'),
  screenTextAllowed: () => invoke<boolean>('screen_text_allowed'),
  /** Auto's pair on this computer (Blurt's language, else the system's; screen_text/direction.rs `Pair::of`) */
  translateAutoPair: () => invoke<{ home: string; other: string | null }>('translate_auto_pair'),
  /** what Alt+Shift+C / Alt+Shift+T read, pruned to what Settings keeps (`screen-text://changed` follows a change) */
  screenTextHistory: () => invoke<ScreenTextHistory>('screen_text_history'),
  screenTextHistoryDelete: (ids: string[]) => invoke<void>('screen_text_history_delete', { ids }),
  screenTextHistoryClear: () => invoke<void>('screen_text_history_clear'),
  /** dictation on Model Studio with this measured speech model (null: Qwen3-ASR Flash) */
  dictationDashscopeModel: (model: string | null) => invoke<void>('dictation_dashscope_model', { model }),
  /** the dictation key pressed in Blurt's own window: the key hook doesn't hear those (engine.rs `forward_key`) */
  dictationKey: (code: string, down: boolean) => invoke<void>('dictation_key_forward', { code, down }),
  /** dictation's key and cancel key where they are a combination, and what is wrong with them (hotkeys.rs) */
  dictationKeyRows: () => invoke<{ key: HotkeyRow | null; cancel: HotkeyRow | null }>('dictation_key_rows'),
  savedInfo: () => invoke<SavedItem[]>('dictation_saved'),
  savedInfoPut: (i: SavedItem, at?: number) => invoke<SavedResult>('dictation_saved_put', { ...i, at: at ?? null }),
  savedInfoRemove: (id: string) => invoke<SavedResult>('dictation_saved_remove', { id }),
  /** the apps dictated into, most used first, then `more` (executables' names or paths) */
  dictationApps: (more: string[]) => invoke<UsedApp[]>('dictation_apps', { more }),
  /** Add App…: a program picked in a file dialog (its path), null when cancelled */
  dictationAppPick: () => invoke<string | null>('dictation_app_pick'),
  /** a kept recording's bytes, where the webview can't play the file from its address */
  dictationAudio: (path: string) => invoke<ArrayBuffer>('dictation_audio', { path }),
  /** Blurt listens or records now; `mic://use` says when that changes for a microphone */
  micInUse: () => invoke<boolean>('mic_in_use'),
  dictationHistory: () => invoke<DictationHistory>('dictation_history'),
  dictationEdit: (edit: DictationEdit) => invoke<{ ok: boolean; deleted?: DictationEntry[] }>('dictation_history_edit', { edit }),
  dictationItem: (id: string, project: string | null, lang: string) =>
    invoke<{ item: { id: string; uid: string; title?: string; already?: boolean } }>('dictation_history_item', { id, project, lang }),
  dictationRetry: (id: string) => invoke<{ entry: DictationEntry }>('dictation_retry', { id }),
  copyText: (text: string) => invoke<void>('clipboard_write', { text }),
  cloudSummary: () => invoke<CloudSummary>('cloud_summary'),
  /** `region`: for a service with two addresses; the key is tried at that one and the service saved with it */
  cloudConnect: (preset: string, key: string, region: string | null = null) =>
    invoke<{ ok: boolean; ms?: number; code?: string; error?: string; summary?: CloudSummary }>('cloud_connect', { preset, key, region, baseUrl: null }),
  /** a connected service's sheet (dictation/commands.rs `cloud_edit`), saved to the same service so its jobs stay: a typed
   *  `key` is tried first and replaces the saved one only when it works, '' keeps it. `test`: only tries, saves nothing */
  cloudEdit: (a: CloudEdit & { name?: string | null; appId?: string | null; test: boolean }) =>
    invoke<{ ok: boolean; ms?: number; code?: string; summary?: CloudSummary }>('cloud_edit', {
      id: a.id, region: a.region ?? null, baseUrl: a.baseUrl ?? null, name: a.name ?? null, appId: a.appId ?? null, key: a.key, test: a.test,
    }),
  /** the same on the service's speech recogniser (Model Studio, OpenAI): the sheet's second line after Test */
  cloudEditSpeech: (a: CloudEdit) =>
    invoke<{ ok: boolean; ms?: number; code?: string }>('cloud_edit_speech', { id: a.id, region: a.region ?? null, baseUrl: a.baseUrl ?? null, key: a.key }),
  cloudDisconnect: (id: string) => invoke<CloudSummary>('cloud_disconnect', { id }),
  /** Advanced → Custom Model… (dictation/commands.rs `cloud_custom_connect`): the job is tested on the model first; only
   *  then is the service saved and the job put on it. `service`: a connected one's id (its key kept unless one is typed);
   *  else a new one of `preset`. `jobs` (Add Cloud Model's 用于 boxes): each is checked in turn, nothing saved unless all
   *  pass, then each is put on the model; a failure names its `job`. */
  cloudCustomConnect: (a: { job?: string; jobs?: string[]; service?: string | null; preset?: string | null; region?: string | null; baseUrl?: string | null; name?: string | null; key: string; model: string }) =>
    invoke<{ ok: boolean; ms?: number; code?: string; job?: string; service?: string; summary?: CloudSummary }>('cloud_custom_connect', {
      job: a.job ?? null, jobs: a.jobs ?? null, service: a.service ?? null, preset: a.preset ?? null, region: a.region ?? null, baseUrl: a.baseUrl ?? null, name: a.name ?? null, key: a.key, model: a.model,
    }),
  onboarding: () => invoke<Onboarding>('onboarding_get'),
  onboardingStep: (step: number) => invoke<void>('onboarding_step', { step }),
  onboardingFinish: (login: boolean | null) => invoke<LoginItem>('onboarding_finish', { login }),
  onboardingRetrySetup: () => invoke<boolean>('onboarding_retry_setup'),
  /** what the first run shows: the keyboard ("keys"; "keys_say": its dictation key only moves), the key's check, neither */
  onboardingPage: (page: 'keys' | 'keys_say' | 'check' | null) => invoke<void>('onboarding_page', { page }),
  /** the drawn dictation key pressed / let go with the mouse */
  onboardingDictationKey: (down: boolean) => invoke<void>('onboarding_dictation_key', { down }),
  mic: () => invoke<MicState>('onboarding_mic'),
  micSettings: () => invoke<void>('onboarding_mic_settings'),
  loginItem: () => invoke<LoginItem>('login_item_get'),
  setLoginItem: (on: boolean) => invoke<LoginItem>('login_item_set', { on }),
  reveal: (path: string) => invoke<void>('reveal', { path }),
  openUrl: (url: string) => invoke<void>('open_external', { url }),
  captureStart: () => invoke<string>('capture_start', { opts: { pick: true } }),
  captureControl: (cmd: string) => invoke<void>('capture_control', { cmd }),
  voice: () => invoke<void>('voice_start'),
  /** what a shortcut does, from a click on its drawn key (Home): snap | voice | text | translate | record */
  pressShortcut: (action: string) => invoke<void>('shortcut_press', { action }),
  // the main window's writes (docs/design/windows-parity/main-window.md)
  undoState: (uids: string[], to: State) => invoke('items_undo_state', { uids, to }),
  addItem: (project: string, item: Record<string, unknown>) => invoke<{ uid?: string; item?: { uid?: string } } | null>('items_add', { project, item }),
  /** something dropped on an item (drag-drop.md §4): pictures as frames, files referenced, text after the details;
   *  `restore`: the `before` an earlier call returned (the Undo) */
  attachItem: (uid: string, frames: string[], files: string[], text: string | null, restore?: unknown) =>
    invoke<AttachResult>('items_attach', { uid, frames, files, text, restore: restore ?? null }),
  /** the island cards of the drag under way, if it is one (Windows: their own drag; elsewhere none) */
  cardsDragging: () => invoke<CardRef[] | null>('cards_dragging'),
  /** island cards dropped on a project (or a project's list): filed there ("inbox": Unassigned) */
  cardsFile: (cards: CardRef[], project: string) => invoke<void>('cards_file', { cards, project }),
  /** island cards dropped on an item: added to it, then taken; Undo: attachItem(restore) + cardsPutBack */
  cardsAttach: (cards: CardRef[], uid: string) => invoke<AttachResult>('cards_attach', { cards, uid }),
  cardsPutBack: (cards: CardRef[]) => invoke<void>('cards_put_back', { cards }),
  /** Ctrl+V: what the system clipboard holds, read natively (pictures and files by path, else the text; Blurt's own
   *  copies and a document's picture of itself left out) */
  clipboardThings: () => invoke<{ images: string[]; files: string[]; text: string | null; rich?: boolean; ours?: boolean }>('clipboard_things'),
  /** a drop or paste event for the drag log (BLURT_HOME/logs/card-drag.log; never words) */
  dragLog: (event: Record<string, unknown>) => invoke<void>('drag_log', { event }),
  /** the review page's Show in folder / open of a file it was served (review_file: only files a loaded doc names) */
  reviewFile: (path: string, open: boolean) => invoke<string>('review_file', { path, open }),
  /** the item detail's Add Image or File…: the Open dialog, then attached as a drop is (null: cancelled) */
  addFiles: (uid: string) => invoke<AttachResult | null>('items_add_files', { uid }),
  /** dropped files' paths (Linux: from text/uri-list): which are folders; the files may show as thumbnails */
  dropPaths: (paths: string[]) => invoke<{ path: string; dir: boolean }[]>('drop_paths', { paths }),
  exportBundle: (uids: string[], name: string, lang: string) => invoke<{ path?: string } | null>('items_export_bundle', { uids, name, lang }),
  pickImages: () => invoke<string[]>('pick_images'),
  removeProject: (id: string) => invoke<Record<string, unknown>>('projects_remove', { id }),
  restoreProject: (removed: unknown) => invoke('projects_restore', { removed }),
  enrich: (uids: string[], project: string | null) => invoke<string>('items_enrich', { uids, project }),
  /** rows dragged out as Windows' own file drag (mainwin.rs); false: not here, the page's own drag goes on */
  dragOut: (uids: string[]) => invoke<boolean>('items_drag_out', { uids }),
  dragOutAvailable: () => invoke<boolean>('items_drag_out_available'),
  /** a pasted / dropped picture's bytes → a temporary file for New Item (its path) */
  saveTempImage: async (f: Blob & { name?: string }) =>
    inTauri
      ? tauriInvoke<string>('save_temp_image', new Uint8Array(await f.arrayBuffer()), { headers: { 'x-name': f.name || 'pasted.png' } })
      : `/tmp/blurt-new-item/${f.name || 'pasted.png'}`,
  updateCheck: () => invoke<{ configured: boolean; available?: boolean; version?: string }>('update_check'),
  // Settings' backends (src-tauri/src/housekeeping.rs; docs/design/windows-parity/settings.md)
  updateInstall: () => invoke<void>('update_install'),
  updateState: () => invoke<{ configured: boolean; pending: string | null }>('update_state'),
  appContract: () => invoke<{ skill: number | null; app: number; mismatch: 'skill_older' | 'app_older' | null }>('app_contract'),
  appContractHelp: () => invoke<void>('app_contract_help'),
  storageScan: () => invoke<StorageScan>('storage_scan'),
  storageTrash: (paths: string[]) => invoke<string[]>('storage_trash', { files: paths }),
  // Storage → Data location (location.rs): where the data is, the folder dialog + its check, the move (then a restart)
  storageLocation: () => invoke<StorageLocation>('storage_location'),
  storageLocationPick: (title: string) => invoke<LocationCheck>('storage_location_pick', { title }),
  // Settings → General → Cards → Agents… (island.rs; card_drop.rs AGENTS): the agent apps a card goes into as the
  // picture's path + its note — the built-ins, each switched on or off, then the programs the user added
  agentApps: () => invoke<AgentApp[]>('agent_apps_get'),
  /** a built-in switched on / off, a program added (on) or removed (off) → the rows */
  setAgentApp: (id: string, op: 'on' | 'off' | 'add' | 'remove') => invoke<AgentApp[]>('agent_apps_set', { id, op }),
  /** Add Program…: the Open dialog for programs → their ids (executable stems), or cancel */
  pickAgentApps: (title: string) => invoke<{ ids?: string[]; cancel?: boolean }>('agent_apps_pick', { title }),
  storageLocationCheck: (folder: string | null) => invoke<LocationCheck>('storage_location_check', { folder }),
  storageLocationMove: (folder: string | null) => invoke<LocationCheck>('storage_location_move', { folder }),
  videosTrash: (days: number | null) => invoke<{ count: number; bytes: number }>('videos_trash', { days }),
  videosAutoSet: (days: number | null) => invoke<{ auto_days: number | null }>('videos_auto_set', { days }),
  cloudCurated: () => invoke<{ jobs: Record<string, CuratedOption[]> }>('cloud_curated'),
  cloudJobSet: (job: string, service: string | null, model: string | null) => invoke<CloudSummary>('cloud_job_set', { job, service, model }),
  asrAutoApply: () => invoke<Record<string, unknown>>('asr_auto_apply'),
  agentsRegistry: () => invoke<AgentRegistry>('agents_registry'),
  agentsInstall: (id: string, dryRun: boolean) => invoke<InstallPlan>('agents_install', { id, dryRun }),
  agentsManual: () => invoke<AgentManual>('agents_manual'),
  agentsCustom: (o: { name?: string; remove?: string }) => invoke<{ ok: boolean; id?: string }>('agents_custom', o),
  /** $BLURT_HOME/run/mcp-clients.json: {client name: {at, version, via?}} */
  mcpClients: () => invoke<Record<string, { at: number; version?: string | null; via?: string }>>('mcp_clients'),
  /** the Save dialog, then the skill zipped; null: cancelled */
  skillZip: () => invoke<{ path: string } | null>('skill_zip'),
  agentsTest: (id: string) => invoke<{ ok: boolean; secs?: number; class?: string | null; timeout?: boolean }>('agents_test', { id }),
  // dictation's microphone and word list (dictation/commands.rs)
  dictationMics: () => invoke<{ default: string | null; devices: string[] }>('dictation_mics'),
  /** an app's icon as Windows shows it (a PNG data URL), null when there is none: dictation/commands.rs `app_icon` */
  appIcon: (exe: string) => invoke<string | null>('app_icon', { exe }),
  dictationWords: () => invoke<{ terms: VocabTerm[] }>('dictation_words'),
  /** the Open dialog, then the file's words into the list; null: cancelled */
  dictationWordsImport: () => invoke<{ /** null: the file can’t be read */ read: number | null; added: string[] } | null>('dictation_words_import'),
  dictationWordsExport: (name: string) => invoke<void>('dictation_words_export', { name }),
  dictationWordsEdit: (op: 'add' | 'remove' | 'remove_list' | 'rename' | 'accept' | 'reject' | 'restore' | 'suggest', term: string, to?: string) =>
    invoke<Record<string, unknown>>('dictation_words_edit', { op, term, to: to ?? null }),
  feedbackSend: (ids: string[], context: boolean, preview = false) => invoke<Record<string, any>>('feedback_send', { ids, context, preview }),
  /** Volcengine Speech: App ID + Access Token, tested on a short clip, kept as one Credential Manager item */
  cloudConnectSpeech: (appId: string, token: string) =>
    invoke<{ ok: boolean; ms?: number; code?: string; summary?: CloudSummary }>('cloud_connect_speech', { appId, token }),
  cloudSpeechAppId: () => invoke<string | null>('cloud_speech_app_id'),
  modelDownloadCancel: () => invoke<boolean>('model_download_cancel'),
  // Only my voice (housekeeping.rs): the voice profile; the take's progress comes as 'voiceprint://changed'
  voiceprintStatus: () => invoke<VoiceprintStatus>('voiceprint_status'),
  voiceprintPrepare: () => invoke<VoiceprintStatus & { ok: boolean; code?: string }>('voiceprint_prepare'),
  voiceprintStart: () => invoke<void>('voiceprint_start'),
  voiceprintStop: (finish: boolean) => invoke<void>('voiceprint_stop', { finish }),
  voiceprintClear: () => invoke<VoiceprintStatus>('voiceprint_clear'),
  // Set Up with Agent… (control.rs): the instruction, and the live list of what the agent did ('agent-setup://changed')
  agentSetupInstruction: () => invoke<{ guide: string; setup: string }>('agent_setup_instruction'),
  agentSetupState: () => invoke<AgentSetupState>('agent_setup_state'),
  agentSetupStop: () => invoke<AgentSetupState>('agent_setup_stop'),
  agentSetupDismiss: () => invoke<AgentSetupState>('agent_setup_dismiss'),
  // Blurt on the phone (src-tauri/src/remote.rs, docs/design/remote-protocol.md §The desktop app): Settings → Remote Control.
  // Every change also comes as 'remote://status' (onRemoteStatus).
  remoteStatus: () => invoke<RemoteStatus>('remote_status'),
  /** on: listen, advertise, and make a code good for one phone for two minutes; off: take the code down */
  remoteShowPairing: (on: boolean) => invoke<RemoteStatus>('remote_show_pairing', { on }),
  remotePairingLinkCopied: () => invoke<void>('remote_pairing_link_copied'),
  /** the yes or no for the phone in `asking` */
  remoteAnswerPairing: (yes: boolean, digits: string) => invoke<RemoteStatus>('remote_answer_pairing', { yes, digits }),
  remoteRemoveDevice: (id: string) => invoke<RemoteStatus>('remote_remove_device', { id }),
  /** a name this computer alone uses for a paired device (nothing is sent); '' goes back to its own */
  remoteRenameDevice: (id: string, name: string) => invoke<RemoteStatus>('remote_rename_device', { id, name }),
  /** "" clears it; rejects with the reason when it doesn't parse */
  remoteSetRelay: (address: string) => invoke<RemoteStatus>('remote_set_relay', { address }),
  remoteCheckRelay: (address: string) => invoke<boolean>('remote_check_relay', { address }),
  remoteSetScreenAllowed: (on: boolean) => invoke<RemoteStatus>('remote_set_screen_allowed', { on }),
  remoteSetStayAwake: (on: boolean) => invoke<RemoteStatus>('remote_set_stay_awake', { on }),
  /** Windows: install (one UAC prompt) or remove the system service */
  remoteSetService: (on: boolean) => invoke<RemoteStatus>('remote_set_service', { on }),
  /** the "being controlled" bar's Disconnect: the device waits for its user instead of reconnecting */
  remoteEndSession: () => invoke<void>('remote_end_session'),
  /** the bar's Send Files…: picked there, to the device connected now (false: nothing picked, or it takes no files) */
  remoteSendFiles: () => invoke<boolean>('remote_send_files'),
  /** what's going to or coming from the device connected now; each change also comes as 'remote://transfer' (onRemoteTransfer) */
  remoteTransfers: () => invoke<Transfer[]>('remote_transfers'),
  /** the bar's page measured itself: its window takes that width, centred again */
  remoteBannerFit: (width: number) => invoke<void>('remote_banner_fit', { width }),
  /** 连接记录, newest first */
  remoteConnections: (limit = 8) => invoke<RemoteConnection[]>('remote_connections', { limit }),
  /** Blurt's go-between for away from home (on by default); used only while no relay of the owner's is set */
  remoteSetGoBetween: (on: boolean) => invoke<RemoteStatus>('remote_set_go_between', { on }),
  /** the prompt for Claude Code or Codex that sets up a relay */
  remoteRelayInstructions: () => invoke<string>('remote_relay_instructions'),
  /** Windows Firewall keeps phones out (`firewall: 'blocked'`): its rule, through Windows' own administrator prompt; answers
   *  once that's done or declined (declined: still 'blocked', no error) */
  remoteAllowFirewall: () => invoke<RemoteStatus>('remote_allow_firewall'),
  // the five capabilities (src-tauri/src/capabilities.rs, docs/design/capabilities.md): which are off; every change —
  // from here, Settings → Dictation's own switch or config.json edited by hand — also comes as 'capabilities://changed'
  capabilities: () => invoke<{ off: string[] }>('capabilities_get'),
  setCapability: (id: string, on: boolean) => invoke<{ off: string[] }>('capability_set', { id, on }),
  /** the Cards page: the cards at the top of the screen now, and those used in other apps in the last 7 days */
  cardsList: () => invoke<{ current: CardInfo[]; history: CardInfo[] }>('cards_list'),
  /** what the Cards panel does to one card, done from the main window */
  cardAction: (action: 'copy' | 'copy_text' | 'remove' | 'restore' | 'reveal' | 'putback' | 'hear', session: string, n: number) =>
    invoke<void>('card_action', { action, session, n }),
};

export const onCapabilities = (cb: (p: { off: string[] }) => void) => listen<{ off: string[] }>('capabilities://changed', cb);

/** A card as the island shows it (blurt-capture overlay::Card + when): `src` the picture's URL ("" for a voice or text
 *  card), `wall` when it was taken, `taken` when it was used in another app (History). Times are epoch seconds. */
export interface CardInfo {
  n: number;
  src: string;
  text?: string | null;
  file?: string | null;
  kind: 'shot' | 'voice' | string;
  session?: string | null;
  ref?: string;
  textCard?: boolean;
  missing?: boolean;
  /** a spoken note without words: being heard now, couldn't be, or there are none in it; absent: it has them */
  words?: 'waiting' | 'failed' | 'none' | null;
  wall?: number | null;
  taken?: number | null;
}

/** What Settings → Remote Control shows (remote-protocol.md §The desktop app). Times are unix milliseconds. */
export interface RemoteStatus {
  listening: boolean;
  /** the code on screen; qrSvg is a complete <svg> the host draws */
  pairing: null | { url: string; qrSvg: string; expiresAt: number };
  /** a new device waits for a yes; the yes is for the one showing the same digits. `kind` from its hello (missing: not known) */
  asking: null | { device: string; digits: string; viaRelay: boolean; kind?: DeviceKind };
  /** every device that can control this computer: phones, and computers driving it (docs/design/remote-desktop-viewer.md) */
  devices: { id: string; name: string; /** the name it gives itself (`name` is the owner's for it, once renamed) */ ownName?: string; lastSeen: number | null; kind?: DeviceKind }[];
  /** files: it takes files (the bar's Send Files…) */
  connected: null | { id: string; name: string; route: RemoteRoute; screen: boolean; files: boolean };
  /** the owner's relay; `goBetween`: the go-between switch (used only while `address` is null); `goBetweenProblem`: why
   *  the go-between couldn't carry the last session it tried (null: fine, or not tried) */
  relay: { address: string | null; fromPhone: boolean; reachable: boolean | null; goBetween: boolean; goBetweenProblem: RemoteGoBetweenProblem | null;
    /** the owner's relay is down and the go-between is used meanwhile */
    fallback: boolean };
  screenAllowed: boolean;
  /** 保持可连接; `battery`: a laptop, where it holds only while plugged in */
  stayAwake: boolean;
  battery: boolean;
  /** Windows: the system service (lock and login screens) is on; null elsewhere */
  service: boolean | null;
  /** it is on and older than this Blurt's: remoteSetService(true) replaces it (one UAC prompt) */
  serviceOld: boolean;
  /** false: Wayland's Remote Desktop not granted yet, or an elevated window in front on Windows */
  canControl: boolean;
  /** a sentence for the user, localised */
  problem: string | null;
  /** Windows Firewall: 'blocked' keeps phones out on this network (remoteAllowFirewall); always 'ok' off Windows */
  firewall: RemoteFirewall;
}
export type RemoteFirewall = 'ok' | 'blocked' | 'unknown';
/** a paired device: a phone, or a computer whose hello listed `viewer` (crates/blurt-remote store.rs DeviceKind) */
export type DeviceKind = 'phone' | 'computer';
/** local: the same network; tailscale / overlay: an overlay network's address; direct: UDP, found through a relay or the
 *  go-between; relay: the owner's relay carries it; goBetween: Blurt's go-between, until the stream moves to the direct path */
export type RemoteRoute = 'local' | 'tailscale' | 'overlay' | 'direct' | 'relay' | 'goBetween' | 'publicRelay';
export type RemoteGoBetweenProblem = 'noDirect' | 'busy';

/** One line of the connection log: a session (`end` null while it lasts) or a new pairing. Times in ms. */
export interface RemoteConnection {
  id: number;
  deviceId: string;
  name: string;
  start: number;
  end: number | null;
  route: string | null;
  paired: boolean;
  /** what moved in that session, never what it was */
  clipboard?: number;
  received?: number;
  sent?: number;
}

export const onRemoteStatus = (cb: (s: RemoteStatus) => void) => listen<RemoteStatus>('remote://status', cb);
/** this computer's clipboard went to the device named (getClipboard): the bar says so for 4 s */
export const onClipboardSent = (cb: (to: string) => void) => listen<string>('remote://clipboard-sent', cb);
export const onRemoteTransfer = (cb: (t: Transfer) => void) => listen<Transfer>('remote://transfer', cb);

export interface VoiceprintStatus {
  enrolled: boolean;
  stale: boolean;
  model_ready: boolean;
  recording?: boolean;
}
export interface VoiceprintEvent {
  phase: 'starting' | 'recording' | 'saving' | 'idle';
  progress?: number;
  level?: number;
  can_finish?: boolean;
  failed?: string;
  learned?: boolean;
  enrolled?: boolean;
  stale?: boolean;
}
export interface AgentSetupStep {
  kind: 'connect' | 'use' | 'download' | 'verify' | string;
  subject: string;
  state: 'running' | 'done' | 'failed';
  name?: string;
}
export interface AgentSetupState {
  active: boolean;
  agent: string | null;
  steps: AgentSetupStep[];
}

export interface StorageScan {
  folders: { path: string; bytes: number; sessions: number }[];
  videos: { session: string; bytes: number; age_days: number }[];
  models: { path: string; folder: string; bytes: number }[];
  files: { key: string; path: string; bytes: number; removable: boolean }[];
  auto_days: number | null;
  /** free space on Blurt's disk (bytes) */
  available?: number | null;
}
/** Where Blurt keeps its data now (location.rs `storage_location`). */
export interface StorageLocation {
  home: string;
  workspace: string;
  /** a folder the user chose (null: the default, ~/.blurt and ~/Blurt) */
  custom: boolean;
  folder: string | null;
  profile: string;
  /** BLURT_HOME / BLURT_WORKSPACE set outside Blurt: the location can't be changed here */
  fixed_by: string | null;
  /** an earlier move's old folders are still being deleted */
  cleanup: boolean;
  moving: boolean;
}
/** Can the data go there (and, from storage_location_move, it is on its way)? `cancel`: the dialog was closed. */
export interface LocationCheck {
  cancel?: boolean;
  ok?: boolean;
  /** same | inside_current | contains_current | has_data | not_writable | no_space | env | moving | busy_recording |
   * busy_dictation | busy_download | busy_job */
  error?: string;
  var?: string;
  /** copy_failed: what went wrong */
  detail?: string;
  folder?: string | null;
  home?: string;
  workspace?: string;
  bytes?: number;
  free?: number | null;
  /** Python and its packages are downloaded again at the new place */
  redownload?: boolean;
}
/** `storage://move` while the data is copied. */
export type MoveProgress = { phase: 'copy'; done: number; total: number } | { phase: 'restart' } | { phase: 'error'; error: string; detail?: string };
export const onStorageMove = (cb: (p: MoveProgress) => void) => listen<MoveProgress>('storage://move', cb);
export interface CuratedOption {
  service: string;
  model: string;
  name: string;
  regions?: string[];
  note?: string;
}
export interface AgentDef {
  id: string;
  name: string;
  headless?: boolean;
  fix?: Record<string, string>;
  install?: Record<string, string>;
  processing?: Record<string, unknown>;
  app?: unknown;
  /** what to do in the agent after Connect (WorkBuddy: trust the connector) */
  after?: Record<string, string>;
  site?: string;
  edition?: Record<string, string>;
}
export interface AgentRegistry {
  agents: AgentDef[];
  failures: { id: string; reason: Record<string, string> }[];
}
export interface InstallChange {
  action: string;
  path?: string;
  target?: string;
  points_to?: string;
  argv?: string[];
  key?: string[];
  ok?: boolean;
  error?: string;
  how?: string;
  what?: string;
  command?: string[];
  /** toml_set (Codex): the tools whose calls stop asking, and the config lines that say so */
  tools?: string[];
  lines?: string[];
}
export interface InstallPlan {
  ok?: boolean;
  applied?: boolean;
  changes: InstallChange[];
}
