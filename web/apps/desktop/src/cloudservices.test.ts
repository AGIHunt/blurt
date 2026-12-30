// Settings → Models → the cloud services (docs: the 2026-11-16 "cloud services from the top" round): what Add Cloud
// Model offers, which jobs its 用于 boxes have, what a connected service's row says uses it, and when it offers
// Use for Dictation.
import { describe, expect, it } from 'vitest';
import { api } from './api';
import { mockInvoke } from './mock';
import { addSheetServices, cloudAskFor, editStart, hearing, listIn, markAsked, offersDictation, readsInCloud, regionAddress, serviceModel, sheetJobs, speechModels, systemRegion, takesUp, textPreset, usesOf, withReading } from './settings/cloudPresets';

describe('Add Cloud Model lists every service', () => {
  it('the curated ones not added yet, then every other preset, the user’s own last and always', () => {
    const { curated, others } = addSheetServices([], true);
    expect(curated).toEqual(['deepseek', 'dashscope', 'volcengine-speech']);
    expect(others).toEqual(['volcengine', 'moonshot', 'zhipu', 'minimax', 'xiaomi', 'openai', 'groq', 'anthropic', 'gemini', 'openrouter', 'custom-openai', 'custom-anthropic']);
  });

  it('a service added is gone from the list; the user’s own address never is', () => {
    const { curated, others } = addSheetServices(['deepseek', 'moonshot', 'custom-openai'], true);
    expect(curated).toEqual(['dashscope', 'volcengine-speech']);
    expect(others).not.toContain('moonshot');
    expect(others.slice(-2)).toEqual(['custom-openai', 'custom-anthropic']);
  });

  it('Volcengine Speech only where it is offered; no other speech-only service ever', () => {
    const { curated, others } = addSheetServices([], false);
    expect(curated).toEqual(['deepseek', 'dashscope']);
    expect(others).not.toContain('volcengine-speech');
  });

  it('from a speech row: only services that recognise speech, Model Studio first', () => {
    const { curated, others } = addSheetServices(['deepseek'], true, 'note', ['dashscope', 'volcengine-speech']);
    expect(curated).toEqual(['dashscope', 'volcengine-speech']);
    expect(others).toEqual(['openai', 'groq', 'custom-openai']);
    expect(addSheetServices(['openai'], false, 'dictation', ['dashscope', 'volcengine-speech'])).toEqual({ curated: ['dashscope'], others: ['groq', 'custom-openai'] });
  });

  it('from a text row: every text service, the measured ones for it first', () => {
    const { curated, others } = addSheetServices([], true, 'vision', ['dashscope']);
    expect(curated).toEqual(['dashscope']);
    expect(others[0]).toBe('deepseek');
    expect(others).not.toContain('volcengine-speech');
    expect(others.slice(-2)).toEqual(['custom-openai', 'custom-anthropic']);
  });

  it('a connected service’s speech models: its default, then the ones added; a relay has only its own', () => {
    expect(speechModels({ preset: 'groq', models: { speech: ['whisper-large-v3', 'whisper-large-v3-turbo'] } })).toEqual(['whisper-large-v3-turbo', 'whisper-large-v3']);
    expect(speechModels({ preset: 'openai', base_url: 'https://relay.example/v1' })).toEqual([]);
    expect(speechModels({ preset: 'custom-openai', base_url: 'https://a.example/v1', models: { speech: ['m'] } })).toEqual(['m']);
    expect(speechModels({ preset: 'dashscope' })).toEqual([]);
    expect(serviceModel('cloud:custom-1:org/asr:v2')).toEqual({ service: 'custom-1', model: 'org/asr:v2' });
    expect(serviceModel('sensevoice-small')).toBeNull();
  });

  it('the 用于 boxes: the jobs this build has, Copy Text unchecked', () => {
    expect(sheetJobs({ dictation: true, screenText: true })).toEqual([{ job: 'polish', on: true }, { job: 'translate', on: true }, { job: 'vision', on: false }]);
    expect(sheetJobs({ dictation: true, screenText: false }).map((j) => j.job)).toEqual(['polish', 'translate']);
    expect(sheetJobs({ dictation: false, screenText: false })).toEqual([]);
  });
});

describe('a connected service says what uses it', () => {
  const ds = { id: 'dashscope', preset: 'dashscope' };
  const jobs = ['polish', 'translate', 'vision'] as const;
  it('the text jobs routed to it, of the ones this build has; translate follows polish', () => {
    expect(usesOf(ds, { polish: { service: 'dashscope', model: 'm' }, translate: null, vision: { service: 'deepseek', model: 'x' } }, [...jobs])).toEqual(['polish', 'translate']);
    expect(usesOf(ds, { polish: { service: 'deepseek', model: 'm' } }, [...jobs])).toEqual([]);
    expect(usesOf(ds, { vision: { service: 'dashscope', model: 'q' } }, ['polish', 'translate'])).toEqual([]);
  });

  it('the speech jobs on it, one name when it is all of them', () => {
    const on = (dictation: string | null, batch: string, note: string) => [{ row: 'dictation' as const, id: dictation }, { row: 'batch' as const, id: batch }, { row: 'note' as const, id: note }];
    expect(hearing(ds, on('qwen3-asr-flash', 'sensevoice-small', 'sensevoice-small'))).toEqual(['dictation']);
    expect(hearing(ds, on('qwen3-asr-flash', 'qwen3-asr-flash', 'qwen3-asr-flash'))).toEqual(['recognition']);
    expect(hearing({ id: 'custom-1', preset: 'custom-openai' }, on('cloud:custom-10:m', 'cloud:custom-1:org/a:b', 'x'))).toEqual(['batch']);
    expect(hearing(ds, on(null, 'sensevoice-small', 'cloud:openai:gpt-transcribe'))).toEqual([]);
  });

  it('the list reads as a sentence in each language', () => {
    expect(listIn(['听写', '听写润色', '翻译'], 'zh-Hans')).toBe('听写、听写润色、翻译');
    expect(listIn(['Dictation', 'Translate'], 'en')).toBe('Dictation, Translate');
  });
});

describe('Use for Dictation', () => {
  const local = { selected: 'sensevoice-small', selected_cloud: false, cloud_allowed: true };
  it('a speech service with a key, dictation built, cloud recognition allowed, not already on it', () => {
    expect(offersDictation('dashscope', true, true, local)).toBe(true);
    expect(offersDictation('volcengine-speech', true, true, local)).toBe(true);
    expect(offersDictation('openai', true, true, local)).toBe(false);
    expect(offersDictation('deepseek', true, true, local)).toBe(false);
    expect(offersDictation('dashscope', false, true, local)).toBe(false);
    expect(offersDictation('dashscope', true, false, local)).toBe(false);
    expect(offersDictation('dashscope', true, true, { ...local, cloud_allowed: false })).toBe(false);
    expect(offersDictation('dashscope', true, true, { selected: 'qwen3-asr-flash', selected_cloud: true })).toBe(false);
    expect(offersDictation('dashscope', true, true, null)).toBe(false);
  });
});

describe('a connected service’s sheet', () => {
  const ds = textPreset('dashscope')!;
  it('starts at the service’s region and address', () => {
    expect(editStart({ preset: 'dashscope' })).toEqual({ region: 'china', baseUrl: ds.endpoints[0].base });
    expect(editStart({ preset: 'dashscope', region: 'global' })).toEqual({ region: 'global', baseUrl: ds.endpoints[1].base });
    // an agent connected it by the international address, with no region
    expect(editStart({ preset: 'dashscope', base_url: ds.endpoints[1].base }).region).toBe('global');
    expect(editStart({ preset: 'deepseek' })).toEqual({ region: null, baseUrl: 'https://api.deepseek.com' });
    expect(editStart({ preset: 'custom-openai', base_url: 'https://llm.example.com/v1' })).toEqual({ region: null, baseUrl: 'https://llm.example.com/v1' });
  });

  it('another region brings its address, never over one the user typed', () => {
    expect(regionAddress(ds, ds.endpoints[0].base, 'global')).toBe(ds.endpoints[1].base);
    expect(regionAddress(ds, '', 'china')).toBe(ds.endpoints[0].base);
    expect(regionAddress(ds, 'https://proxy.example/v1', 'global')).toBe('https://proxy.example/v1');
  });

  it('saves to the same service: its jobs stay, a key that fails changes nothing, the key never comes back', async () => {
    await mockInvoke('cloud_connect', { preset: 'dashscope', key: 'sk-first-key', baseUrl: null });
    await mockInvoke('cloud_job_set', { job: 'polish', service: 'dashscope', model: 'deepseek-v4.1-flash' });
    const before: any = await mockInvoke('cloud_summary', {});
    const edit = (a: object) => mockInvoke('cloud_edit', { id: 'dashscope', region: 'global', baseUrl: ds.endpoints[1].base, name: null, appId: null, key: '', test: false, ...a }) as Promise<any>;
    expect(await edit({ key: 'sk-bad' })).toEqual({ ok: false, code: 'auth' });
    expect(await edit({ key: 'sk-empty-account' })).toEqual({ ok: false, code: 'balance' });
    expect(await mockInvoke('cloud_summary', {})).toEqual(before);
    expect(await edit({ test: true })).toEqual({ ok: true, ms: 320 });
    expect(await mockInvoke('cloud_summary', {})).toEqual(before);
    const { ok, summary } = await edit({ key: 'sk-second-key' });
    expect(ok).toBe(true);
    expect(summary.services).toEqual([{ id: 'dashscope', preset: 'dashscope', region: 'global', has_key: true, can_test: true }]);
    expect(summary.routes).toEqual(before.routes);
    expect(JSON.stringify(summary)).not.toContain('sk-');
  });
});

describe('Add asks a service with two addresses for its region', () => {
  it('an international key is tried and saved at the international address', async () => {
    await api.cloudDisconnect('dashscope');
    expect(await api.cloudConnect('dashscope', 'sk-intl-key', 'china')).toMatchObject({ ok: false, code: 'auth' });
    expect((await api.cloudSummary()).services.some((s) => s.id === 'dashscope')).toBe(false);
    const { summary } = await api.cloudConnect('dashscope', 'sk-intl-key', 'global');
    const s = summary!.services.find((x) => x.id === 'dashscope')!;
    expect(s.region).toBe('global');
    expect(editStart(s)).toEqual({ region: 'global', baseUrl: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1' });
  });
  it('starts at the system’s region', () => {
    expect(systemRegion(['zh-CN'])).toBe('china');
    expect(systemRegion(['en-US'])).toBe('global');
  });
});

describe('The add window saves a service once, for the row it was opened from', () => {
  const add = (a: object) => api.cloudAdd({ row: null, key: '', jobs: [], model: '', speech: false, speechModel: '', ...a });
  it('a speech key moves no text job; the row gets the model by its service', async () => {
    for (const s of (await api.cloudSummary()).services) await api.cloudDisconnect(s.id);
    for (const j of ['polish', 'translate', 'vision']) await api.cloudJobSet(j, null, null);
    const r = await add({ row: 'dictation', preset: 'dashscope', region: 'china', key: 'sk-first-key', speech: true, speechModel: 'qwen3-asr-flash' });
    expect(r).toMatchObject({ ok: true, service: 'dashscope', recognizer: 'qwen3-asr-flash|qwen3-asr-flash' });
    expect(r.summary!.routes).toEqual({ polish: null, translate: null, vision: null });
    const own = await add({ row: 'note', preset: 'custom-openai', baseUrl: 'https://a.example/v1', key: 'long-enough', speech: true, speechModel: 'org/asr:v2' });
    expect(own.recognizer).toBe('cloud:custom-1:org/asr:v2');
    // the same service for polish: no key typed again
    const p = await add({ row: 'polish', service: 'custom-1', jobs: ['polish'], model: 'big' });
    expect(p.summary!.routes.polish).toEqual({ service: 'custom-1', model: 'big' });
    expect(p.summary!.services.filter((s) => s.preset === 'custom-openai')).toHaveLength(1);
  });
  it('nothing is saved when a job fails', async () => {
    const before = await api.cloudSummary();
    expect(await add({ preset: 'groq', key: 'gsk_long-enough', speech: true, speechModel: 'mute' })).toEqual({ ok: false, code: 'not_heard', job: 'speech' });
    expect(await add({ preset: 'groq', key: 'gsk_long-enough', jobs: ['polish'], model: 'nope' })).toEqual({ ok: false, code: 'model', job: 'polish' });
    expect(await api.cloudSummary()).toEqual(before);
  });
});

describe('Copy Text from Screen asks a model only with its second reading on', () => {
  it('as screen_text/flow.rs reads the setting: off unless it says on', () => {
    for (const v of [true, 'on']) expect(readsInCloud({ record: { screen_text: { refine: v } } })).toBe(true);
    for (const v of [undefined, false, 'off', null]) expect(readsInCloud({ record: { screen_text: { refine: v } } })).toBe(false);
    expect(readsInCloud(undefined)).toBe(false);
  });

  const reading = async () => readsInCloud(((await mockInvoke('settings_get', {})) as any).config);
  const turn = async (on: boolean) => {
    const st = ((await mockInvoke('settings_get', {})) as any).config.record?.screen_text;
    await mockInvoke('settings_set', { patch: { record: { screen_text: withReading(st, on) } } });
  };
  it('is off by default, and a model picked for it turns nothing on', async () => {
    expect(await reading()).toBe(false);
    await mockInvoke('cloud_job_set', { job: 'vision', service: 'dashscope', model: 'qwen3.6-flash' });
    expect(await reading()).toBe(false);
  });
  it('turns on and off, the other settings of Copy Text kept', async () => {
    await turn(true);
    expect(await reading()).toBe(true);
    await turn(false);
    expect(await reading()).toBe(false);
    expect(withReading({ history_days: 7 }, true)).toEqual({ history_days: 7, refine: 'on' });
    expect(withReading({ history_days: 7, refine: 'on' }, false)).toEqual({ history_days: 7 });
    expect(withReading({ refine: 'on' }, false)).toBeNull();
    expect(withReading(undefined, true)).toEqual({ refine: 'on' });
  });
});

describe('A recording goes to the cloud only after a yes', () => {
  it('asks once about the service that could hear it', () => {
    expect(cloudAskFor({ cloud_ask: 'qwen3-asr-flash' }, {})).toEqual({ id: 'qwen3-asr-flash', preset: 'dashscope', jobs: ['dictation'], local: false });
    expect(cloudAskFor({ cloud_ask: 'openai-compatible', cloud_ask_jobs: ['note'] }, null)).toEqual({ id: 'openai-compatible', preset: 'openai', jobs: ['note'], local: false });
    // a key in the environment: named by who gets the audio
    expect(cloudAskFor({ cloud_ask: 'openai-compatible', cloud_ask_at: 'https://api.groq.com/openai/v1' }, null)?.name).toBe('Groq');
    expect(cloudAskFor({ cloud_ask: 'openai-compatible', cloud_ask_at: 'https://relay.example/v1' }, null)?.name).toBe('relay.example');
    expect(cloudAskFor({ cloud_ask: 'openai-compatible', cloud_ask_at: 'https://api.openai.com/v1' }, null)?.preset).toBe('openai');
    expect(cloudAskFor({ cloud_ask: null }, {})).toBeNull();
    // a model on a connected service: by that service's name
    const mine = [{ id: 'custom-1', preset: 'custom-openai', name: 'Mine', base_url: 'https://a.example/v1' }, { id: 'groq', preset: 'groq' }];
    expect(cloudAskFor({ cloud_ask: 'cloud:custom-1:m' }, null, mine)?.name).toBe('Mine');
    expect(cloudAskFor({ cloud_ask: 'cloud:groq:whisper-large-v3' }, null, mine)?.preset).toBe('groq');
    expect(cloudAskFor({ cloud_ask: 'cloud:gone:m' }, null, mine)).toBeNull();
    const d = markAsked({ key: 'right-alt' }, 'qwen3-asr-flash');
    expect(d).toEqual({ key: 'right-alt', cloud_asked: ['qwen3-asr-flash'] });
    expect(markAsked(d, 'qwen3-asr-flash')).toBe(d);
    expect(cloudAskFor({ cloud_ask: 'qwen3-asr-flash' }, d)).toBeNull();
    expect(cloudAskFor({ cloud_ask: 'volcengine-seedasr' }, d)?.preset).toBe('volcengine-speech');
  });
});

it('what a service added for everything takes up', () => {
  const services = [{ id: 'dashscope' }];
  expect(takesUp(null, undefined, ['polish', 'translate'])).toEqual(['polish', 'translate']);
  expect(takesUp({ services, routes: { polish: { service: 'dashscope' } }, jobs: {} }, undefined, ['polish'])).toEqual([]);
  expect(takesUp({ services, routes: {}, jobs: { polish: 'local' }, pinned: ['polish'] }, undefined, ['polish'])).toEqual(['polish']);
  expect(takesUp({ services, routes: {}, jobs: { polish: 'local' } }, undefined, ['polish'])).toEqual([]);
});
