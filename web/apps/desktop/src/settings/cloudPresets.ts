// The cloud services a Custom Model can be on (the Mac's CloudPreset.all, CloudServices.swift; cloud.rs PRESETS keeps
// the same table for the requests): each one's addresses per region, where its key is made, the model ids its docs
// name (suggestions for the Model ID field), and the key starts only that service uses. custom-openai /
// custom-anthropic are the user's own address. Volcengine Speech isn't here: it has no text models.

export type Region = 'china' | 'global';
export interface Endpoint {
  region: Region | null;
  base: string;
  /** where a key is made */
  page: string;
  /** model ids the docs name, newest first (only for a service whose list can't be read) */
  known?: string[];
}
export interface TextPreset {
  id: string;
  protocol: 'openai' | 'anthropic';
  endpoints: Endpoint[];
  /** a pasted key that starts like this is this service's (only starts no other service uses) */
  keyPrefixes: string[];
}

const MINIMAX = ['MiniMax-M3.1-Flash', 'MiniMax-M3'];
const ZHIPU = ['glm-5.3', 'glm-5.3-flash', 'glm-5.3-flashx', 'glm-4.7-flashx', 'glm-4.7-flash', 'glm-4.6v', 'glm-4.6v-flashx', 'glm-4.6v-flash'];

export const TEXT_PRESETS: TextPreset[] = [
  { id: 'deepseek', protocol: 'openai', keyPrefixes: [], endpoints: [{ region: null, base: 'https://api.deepseek.com', page: 'https://platform.deepseek.com/api_keys' }] },
  { id: 'dashscope', protocol: 'openai', keyPrefixes: [], endpoints: [
    { region: 'china', base: 'https://dashscope.aliyuncs.com/compatible-mode/v1', page: 'https://bailian.console.aliyun.com/?tab=model#/api-key' },
    { region: 'global', base: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1', page: 'https://modelstudio.console.alibabacloud.com/?tab=model#/api-key' },
  ] },
  { id: 'volcengine', protocol: 'openai', keyPrefixes: [], endpoints: [
    { region: 'china', base: 'https://ark.cn-beijing.volces.com/api/v3', page: 'https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey',
      known: ['doubao-seed-2-1-pro-260915', 'doubao-seed-2-1-lite-260915', 'doubao-seed-2-1-turbo-260628', 'doubao-seed-2-0-lite-260428', 'doubao-seed-2-0-mini-260428'] },
    { region: 'global', base: 'https://ark.ap-southeast.bytepluses.com/api/v3', page: 'https://console.byteplus.com/ark/region:ark+ap-southeast-1/apiKey',
      known: ['dola-seed-2-1-turbo-260628', 'seed-2-0-pro-260328'] },
  ] },
  { id: 'moonshot', protocol: 'openai', keyPrefixes: [], endpoints: [
    { region: 'china', base: 'https://api.moonshot.cn/v1', page: 'https://platform.kimi.com/' },
    { region: 'global', base: 'https://api.moonshot.ai/v1', page: 'https://platform.kimi.ai/' },
  ] },
  { id: 'zhipu', protocol: 'openai', keyPrefixes: [], endpoints: [
    { region: 'china', base: 'https://open.bigmodel.cn/api/paas/v4', page: 'https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys', known: ZHIPU },
    { region: 'global', base: 'https://api.z.ai/api/paas/v4', page: 'https://z.ai/manage-apikey/apikey-list', known: ZHIPU },
  ] },
  // sk-cp-: a Token Plan (subscription) key, on the same addresses as a pay-as-you-go one
  { id: 'minimax', protocol: 'openai', keyPrefixes: ['sk-cp-'], endpoints: [
    { region: 'china', base: 'https://api.minimax.cn/v1', page: 'https://platform.minimax.cn/', known: MINIMAX },
    { region: 'global', base: 'https://api.minimax.io/v1', page: 'https://platform.minimax.io/', known: MINIMAX },
  ] },
  { id: 'xiaomi', protocol: 'openai', keyPrefixes: [], endpoints: [
    { region: null, base: 'https://api.xiaomimimo.com/v1', page: 'https://platform.xiaomimimo.com/', known: ['mimo-v2.6-flash', 'mimo-v2.6-pro', 'mimo-v2.5', 'mimo-v2.5-pro'] },
  ] },
  { id: 'openai', protocol: 'openai', keyPrefixes: ['sk-proj-', 'sk-svcacct-', 'sk-admin-'], endpoints: [{ region: null, base: 'https://api.openai.com/v1', page: 'https://platform.openai.com/api-keys' }] },
  { id: 'anthropic', protocol: 'anthropic', keyPrefixes: ['sk-ant-'], endpoints: [{ region: null, base: 'https://api.anthropic.com', page: 'https://platform.claude.com/settings/keys' }] },
  { id: 'gemini', protocol: 'openai', keyPrefixes: ['AIza'], endpoints: [{ region: null, base: 'https://generativelanguage.googleapis.com/v1beta/openai', page: 'https://aistudio.google.com/apikey' }] },
  { id: 'openrouter', protocol: 'openai', keyPrefixes: ['sk-or-'], endpoints: [{ region: null, base: 'https://openrouter.ai/api/v1', page: 'https://openrouter.ai/keys' }] },
  { id: 'custom-openai', protocol: 'openai', keyPrefixes: [], endpoints: [] },
  { id: 'custom-anthropic', protocol: 'anthropic', keyPrefixes: [], endpoints: [] },
];

export const textPreset = (id: string) => TEXT_PRESETS.find((p) => p.id === id);
/** the user's own address (no preset address) */
export const isCustom = (p: TextPreset) => p.endpoints.length === 0;
/** two addresses: the service keeps its region */
export const isRegional = (p: TextPreset) => p.endpoints.length > 1;
/** a preset's address for a region: that region's, else its first */
export const endpointOf = (p: TextPreset, region: Region | null): Endpoint | undefined =>
  p.endpoints.find((e) => region && e.region === region) ?? p.endpoints[0];

/** What a connected service's sheet starts with (the Mac's CloudServiceSheetModel.init): its region and the address it is
 *  at. An address of the preset's other region, kept without one (an agent connected it), is that region. */
export function editStart(s: { preset: string; region?: string; base_url?: string }): { region: Region | null; baseUrl: string } {
  const p = textPreset(s.preset);
  const own = s.base_url?.trim() ?? '';
  if (!p || isCustom(p)) return { region: null, baseUrl: own };
  const at = (own && p.endpoints.find((e) => e.base === own)) || endpointOf(p, (s.region as Region | undefined) ?? null)!;
  return { region: isRegional(p) ? at.region : null, baseUrl: own || at.base };
}

/** The address after another region is picked: that region's, unless the user typed their own. */
export const regionAddress = (p: TextPreset, baseUrl: string, r: Region): string =>
  !baseUrl.trim() || p.endpoints.some((e) => e.base === baseUrl.trim()) ? (endpointOf(p, r)?.base ?? '') : baseUrl;

/** The service a pasted key belongs to, when its start says so (sk-cp-, sk-ant-, sk-or-, AIza…); null when it
 *  doesn't — most keys start with a bare "sk-", and a key is never tried on a service to find out. */
export function detectKey(key: string): string | null {
  const k = key.trim();
  return TEXT_PRESETS.find((p) => p.keyPrefixes.some((x) => k.startsWith(x)))?.id ?? null;
}

/** The system region's pick: mainland China → the China address, anywhere else → the international one. */
export function systemRegion(langs: readonly string[] = typeof navigator === 'undefined' ? [] : [navigator.language, ...(navigator.languages ?? [])]): Region {
  return langs.some((l) => /-CN$/i.test(l) || /^zh-Hans$/i.test(l) || /^zh$/i.test(l)) ? 'china' : 'global';
}

/** an address's host ("api.example.com"): what a service of the user's own is called when it has no name */
export function hostOf(url: string): string {
  try {
    return new URL(url.trim()).host || url;
  } catch {
    return url;
  }
}

/** a server on this computer (Ollama, LM Studio): the text stays here, and it asks for no key (cloud.rs `on_this_computer`) */
export function onThisComputer(url: string): boolean {
  try {
    return ['localhost', '127.0.0.1', '[::1]'].includes(new URL(url.trim()).hostname);
  } catch {
    return false;
  }
}

// ------------------------------------------------------------------ Settings → Models: the services and what uses them

/** the services Blurt measured (Add Cloud Model's first part, DeepSeek first; CloudServiceSheetModel.curated) */
export const CURATED = ['deepseek', 'dashscope', 'volcengine-speech'] as const;
const isCurated = (id: string) => (CURATED as readonly string[]).includes(id);

/** Add Cloud Model's service list: the curated services not added yet (Volcengine Speech only where it is offered),
 *  then — after a divider — every other text preset not added yet, in TEXT_PRESETS order, the user's own address
 *  (custom-openai / custom-anthropic) last and always. */
export function addSheetServices(taken: Iterable<string>, volcOffered: boolean): { curated: string[]; others: string[] } {
  const t = new Set(taken);
  return {
    curated: CURATED.filter((id) => !t.has(id) && (id !== 'volcengine-speech' || volcOffered)),
    others: TEXT_PRESETS.filter((p) => !isCurated(p.id) && (isCustom(p) || !t.has(p.id))).map((p) => p.id),
  };
}

export type TextJob = 'polish' | 'translate' | 'vision';
/** The text jobs this build has, in the job rows' order, and whether Add's 用于 box starts checked: Copy Text from
 *  Screen doesn't (most text models can't read a picture, and it uploads screenshots). */
export function sheetJobs(b: { dictation: boolean; screenText: boolean }): { job: TextJob; on: boolean }[] {
  return [
    ...(b.dictation ? [{ job: 'polish' as const, on: true }, { job: 'translate' as const, on: true }] : []),
    ...(b.screenText ? [{ job: 'vision' as const, on: false }] : []),
  ];
}

/** the services that recognise speech (the Mac's CloudPreset.speech): "Supports speech recognition" */
export const SPEECH_PRESETS = ['dashscope', 'volcengine-speech', 'openai'];
/** The recogniser dictation uses on a service, by an explicit click only: Model Studio's measured one (Qwen3-ASR
 *  Flash), Volcengine Speech's Seed-ASR. Not OpenAI. */
export const RECOGNISER: Record<string, string> = { dashscope: 'qwen3-asr-flash', 'volcengine-speech': 'volcengine-seedasr' };

/** The cloud service to ask about before dictation may use it: nothing here can hear one (`cloud_ask`: transcribe.py), and it
 *  wasn't asked about before (record.dictation.cloud_asked). */
export function cloudAskFor(m: { cloud_ask?: string | null; cloud_ask_jobs?: string[]; cloud_ask_at?: string; selected_cloud?: boolean; ready?: boolean } | null | undefined, dictation: unknown): CloudAsk | null {
  const id = m?.cloud_ask;
  const asked = (dictation as { cloud_asked?: unknown } | null | undefined)?.cloud_asked;
  if (!id || (Array.isArray(asked) && asked.includes(id))) return null;
  // the OpenAI-compatible one by who gets the audio: a key in the environment may be Groq's, or a relay's
  const host = m?.cloud_ask_at ? hostOf(m.cloud_ask_at) : '';
  const other = id === 'openai-compatible' && host && host !== 'api.openai.com';
  const preset = other ? undefined : id === 'openai-compatible' ? 'openai' : Object.keys(RECOGNISER).find((p) => RECOGNISER[p] === id);
  if (!preset && !other) return null;
  return { id, preset, name: other ? (host === 'api.groq.com' ? 'Groq' : host) : undefined, jobs: m?.cloud_ask_jobs ?? ['dictation'], local: !!m?.ready && !m?.selected_cloud };
}
/** `local`: dictation has a model on this computer, only the other jobs don't */
export type CloudAsk = { id: string; preset?: string; name?: string; jobs: string[]; local: boolean };
/** record.dictation with that service asked about (the rest as it is: the merge replaces the object whole) */
export function markAsked(dictation: unknown, id: string): Record<string, unknown> {
  const d = (dictation && typeof dictation === 'object' ? dictation : {}) as Record<string, unknown>;
  const asked = Array.isArray(d.cloud_asked) ? (d.cloud_asked as string[]) : [];
  return asked.includes(id) ? d : { ...d, cloud_asked: [...asked, id] };
}

type Route = { service: string; model: string } | null | undefined;
type Dict = { selected?: string; selected_cloud?: boolean; cloud_allowed?: boolean } | null | undefined;
/** dictation recognises on this preset's service now */
export const dictatesOn = (preset: string, d: Dict) => !!d?.selected_cloud && !!RECOGNISER[preset] && d.selected === RECOGNISER[preset];

/** A connected service's row offers Use for Dictation: a service with a recogniser, dictation built here, Privacy
 *  letting recognition leave the computer, and dictation not on it already. */
export function offersDictation(preset: string, hasKey: boolean, dictationBuilt: boolean, d: Dict): boolean {
  return hasKey && dictationBuilt && !!RECOGNISER[preset] && !!d && d.cloud_allowed !== false && !dictatesOn(preset, d);
}

/** Copy Text from Screen asks its model only while the second reading is on (record.screen_text.refine, as
 *  screen_text/flow.rs reads it): off, every picture is read on this computer, whatever model the job has. */
export const readsInCloud = (cfg: { record?: { screen_text?: { refine?: unknown } } } | null | undefined): boolean => {
  const v = cfg?.record?.screen_text?.refine;
  return v === true || v === 'on';
};

/** record.screen_text with the second reading switched on or off (the Mac's ScreenTextRefine.setOn): off is the key
 *  gone, and nothing left is null, which removes the whole entry. */
export function withReading(st: Record<string, unknown> | null | undefined, on: boolean): Record<string, unknown> | null {
  const { refine: _, ...rest } = st ?? {};
  const o = on ? { ...rest, refine: 'on' } : rest;
  return Object.keys(o).length ? o : null;
}

/** What uses a connected service, in the rows' order: dictation first when it recognises there, then the text jobs
 *  whose route is this service (translate follows polish until it has its own route). */
export function usesOf(service: { id: string; preset: string }, routes: Record<string, Route>, jobs: TextJob[], d: Dict): ('dictation' | TextJob)[] {
  const route = (j: TextJob) => routes[j] ?? (j === 'translate' ? routes.polish : null);
  return [...(dictatesOn(service.preset, d) ? ['dictation' as const] : []), ...jobs.filter((j) => route(j)?.service === service.id)];
}

/** "听写润色、翻译" / "Polish, Translation": a list in a sentence */
export const listIn = (names: string[], lang: string) => names.join(/^zh/i.test(lang) ? '、' : ', ');
