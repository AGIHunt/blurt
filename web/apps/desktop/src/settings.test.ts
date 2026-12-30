// Settings' catalog and search (the Mac's SettingsCatalogTests): every row's words exist in both languages, the
// search finds what the Mac's finds, and the settings strings match key for key.
import { describe, expect, it } from 'vitest';
import SET_EN from './locales/settings.en.json';
import SET_ZH from './locales/settings.zh-Hans.json';
import { offSet } from './capabilities';
import { PAGES } from './places';
import { ENTRIES, MOVED, MOVED_ROW, pane, paneOf, PANES, placeOf, redirect, results, ROW_TAB, SECTIONS, SETTINGS_PANES, SHORTCUT_SECTIONS, SUGGESTIONS, TABS, target, textIn } from './settings/catalog';

const ph = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join(',');

describe('settings strings', () => {
  it('en and zh-Hans have the same keys and placeholders', () => {
    expect(Object.keys(SET_ZH).sort()).toEqual(Object.keys(SET_EN).sort());
    for (const [k, v] of Object.entries(SET_EN)) expect(ph(SET_ZH[k as keyof typeof SET_ZH]), k).toBe(ph(v));
  });
  it('every pane, group, section and row has its words in both languages', () => {
    const keys = [
      ...PANES.map((p) => p.title),
      ...Object.values(TABS).flatMap((l) => l.map((x) => x.title)),
      ...Object.values(SECTIONS),
      ...ENTRIES.flatMap((e) => [e.title, e.detail, e.more].filter((k): k is string => !!k)),
      ...SUGGESTIONS,
    ];
    for (const k of keys) {
      expect(textIn(k, 'en'), k).toBeTruthy();
      expect(textIn(k, 'zh-Hans'), k).toBeTruthy();
    }
  });
  it('the Mac says nothing about its own system here', () => {
    for (const k of ENTRIES.flatMap((e) => [e.title, e.detail, e.more].filter((x): x is string => !!x))) {
      expect(textIn(k, 'en'), k).not.toMatch(/⌘|⌥|macOS|Finder|notch|Keychain|Option key/);
      expect(textIn(k, 'zh-Hans'), k).not.toMatch(/⌘|⌥|macOS|访达|刘海|钥匙串/);
    }
  });
  it('ids are unique and every section a row names exists', () => {
    expect(new Set(ENTRIES.map((e) => e.id)).size).toBe(ENTRIES.length);
    for (const e of ENTRIES) if (e.section) expect(SECTIONS[e.section], e.id).toBeTruthy();
    expect(SHORTCUT_SECTIONS.flatMap((s) => s.actions)).not.toContain('marker');
  });
});

describe('settings search', () => {
  const panes = (q: string, l: 'en' | 'zh-Hans' = 'en') => results(q, l).map((g) => g.pane);
  it('a pane named by its start is found as a whole and leads', () => {
    const r = results('short', 'en');
    expect(r[0]).toMatchObject({ pane: 'shortcuts', paneHit: true });
    expect(results('快捷', 'zh-Hans')[0]).toMatchObject({ pane: 'shortcuts', paneHit: true });
  });
  it('a pane found only by its keywords ("hotkey")', () => {
    expect(results('hotkey', 'en')[0]).toMatchObject({ pane: 'shortcuts', paneHit: true });
  });
  it('rows by their own words, in either language', () => {
    expect(results('language', 'en').flatMap((g) => g.hits.map((h) => h.entry.id))).toContain('general.language');
    expect(results('language', 'zh-Hans').flatMap((g) => g.hits.map((h) => h.entry.id))).toContain('general.language');
    expect(panes('翻译', 'zh-Hans')).toEqual(expect.arrayContaining(['dictation', 'screentext']));
    expect(results('voice', 'en').flatMap((g) => g.hits.map((h) => h.entry.id))).toContain('cards.voice_end_on_pause');
  });
  // a user with a key to change types one of these (the Mac's testTheServicesListLeadsForAKey)
  it('the services list leads for a key', () => {
    const words = { 'zh-Hans': ['API', 'API Key', '密钥', 'DeepSeek', 'key', '大模型 API', '网址'], en: ['API', 'api key', 'DeepSeek', 'base url'] } as const;
    for (const l of ['zh-Hans', 'en'] as const) for (const w of words[l]) expect(results(w, l)[0]?.hits[0]?.entry.id, `${l}: ${w}`).toBe('speech.services');
  });
  it('Restore Defaults only by its own words', () => {
    expect(results('restore', 'en').flatMap((g) => g.hits.map((h) => h.entry.id))).toContain('shortcuts.restore');
    expect(results('snap', 'en').flatMap((g) => g.hits.map((h) => h.entry.id))).not.toContain('shortcuts.restore');
  });
  it('a miss is no results; every suggestion finds something', () => {
    expect(results('zzqx', 'en')).toEqual([]);
    for (const k of SUGGESTIONS) for (const l of ['en', 'zh-Hans'] as const) expect(results(textIn(k, l)!, l).length, `${k} ${l}`).toBeGreaterThan(0);
  });
});

describe('settings by capability (capabilities.md)', () => {
  it('the five switches are in General, and found by "turn off"', () => {
    const ids = results('turn off', 'en').flatMap((g) => g.hits.map((h) => h.entry.id));
    for (const c of ['dictation', 'cards', 'screen_text', 'recording', 'phone']) expect(ids).toContain(`general.feature.${c}`);
  });
  it("General's old card and recording rows land in their capability's pane", () => {
    expect(redirect('general/general.collect')).toBe('cards/cards.collect');
    expect(redirect('general/countdown')).toBe('recording/recording.countdown');
    expect(redirect('export')).toBe('agents');
    expect(redirect('dictation/dictation.key')).toBe('dictation/dictation.key');
  });
});

describe('where a setting is (2026-12-11)', () => {
  const none = offSet([]);
  it('the Settings page keeps what is global, in this order; each feature page has its options last', () => {
    expect(SETTINGS_PANES.map((p) => p.id)).toEqual(['general', 'speech', 'shortcuts', 'recording', 'agents', 'privacy', 'storage']);
    expect(PANES.filter((p) => p.page).map((p) => p.page)).toEqual(['dictation', 'cards', 'screen_text', 'phone']);
    for (const p of PANES) if (p.page) expect(PAGES).toContain(p.page);
    for (const l of Object.values(TABS)) expect(l[l.length - 1].id).toBe('options');
  });
  it('every row and section is on a page that exists', () => {
    for (const e of ENTRIES) {
      expect(pane(paneOf(e.id)), e.id).toBeTruthy();
      const at = placeOf(paneOf(e.id), e.id);
      if (at.page === 'settings') expect(SETTINGS_PANES.map((p) => p.id), e.id).toContain(at.pane);
      else expect(TABS[at.page].map((t) => t.id), e.id).toContain(at.tab);
      // and the link search and blurt:// use goes there
      expect(target(`${paneOf(e.id)}/${e.id}`, none), e.id).toEqual(at);
    }
    for (const id of Object.keys(ROW_TAB)) expect(placeOf(paneOf(id), id)).toMatchObject({ tab: ROW_TAB[id], row: id });
  });
  it('panes that became a feature page open its options', () => {
    expect(target('dictation', none)).toEqual({ page: 'dictation', tab: 'options', row: null });
    expect(target('cards', none)).toEqual({ page: 'cards', tab: 'options', row: null });
    expect(target('screentext/screentext.allow', none)).toEqual({ page: 'screen_text', tab: 'options', row: 'screentext.allow' });
    expect(target('remote', none)).toEqual({ page: 'phone', tab: 'options', row: null });
    expect(target('dictation/key', none)).toEqual({ page: 'dictation', tab: 'options', row: 'dictation.key' });
  });
  it('old links land where the row is now', () => {
    const lands: [string, object][] = [
      ['projects', { page: 'settings', pane: 'recording', row: 'projects.list' }],
      ['projects/projects.capture_into', { page: 'settings', pane: 'recording', row: 'projects.capture_into' }],
      ['recording/countdown', { page: 'settings', pane: 'recording', row: 'recording.countdown' }],
      ['dictation/dictation.history_saved', { page: 'dictation', tab: 'history', row: 'dictation.history_saved' }],
      ['dictation/dictation.enable', { page: 'settings', pane: 'general', row: 'general.feature.dictation' }],
      ['dictation/dictation.learn', { page: 'dictation', tab: 'words', row: 'dictation.learn' }],
      ['screentext/screentext.history', { page: 'screen_text', tab: 'history', row: 'screentext.history_keep' }],
      ['phone/phone.add', { page: 'phone', tab: 'devices', row: 'phone.devices' }],
      ['phone/phone.computers', { page: 'phone', tab: 'devices', row: 'phone.computers' }],
      ['phone/phone.relay.address', { page: 'phone', tab: 'options', row: 'phone.relay.address' }],
      ['general/general.collect', { page: 'cards', tab: 'options', row: 'cards.collect' }],
      ['general/countdown', { page: 'settings', pane: 'recording', row: 'recording.countdown' }],
      ['cloud', { page: 'settings', pane: 'speech', row: null }],
      ['nonsense', { page: 'settings', pane: 'general', row: null }],
    ];
    for (const [link, to] of lands) expect(target(link, none), link).toEqual(to);
    expect(target(undefined, none)).toEqual({ page: 'settings', pane: null, row: null });
  });
  it('nothing moves to a row that is gone', () => {
    const known = new Set([...ENTRIES.map((e) => e.id), ...Object.keys(SECTIONS), ...Object.keys(ROW_TAB)]);
    for (const to of Object.values(MOVED_ROW)) expect(known.has(to), to).toBe(true);
    for (const to of Object.values(MOVED)) expect(pane(to.split('/')[0]), to).toBeTruthy();
  });
  it('a link into a feature that is off lands on its switch', () => {
    const sw = (c: string) => ({ page: 'settings', pane: 'general', row: `general.feature.${c}` });
    expect(target('cards/cards.collect', offSet(['cards']))).toEqual(sw('cards'));
    expect(target('dictation', offSet(['dictation']))).toEqual(sw('dictation'));
    expect(target('projects', offSet(['recording']))).toEqual(sw('recording'));
    expect(target('projects/projects.capture_into', offSet(['cards']))).toEqual(sw('cards'));
    expect(target('phone/phone.computers', offSet(['phone']))).toEqual(sw('phone'));
  });
  it('search still finds what moved to a feature page', () => {
    const first = (q: string, l: 'en' | 'zh-Hans') => {
      const g = results(q, l)[0];
      return placeOf(g.pane, g.paneHit ? null : g.hits[0].entry.id);
    };
    expect(first('麦克风', 'zh-Hans')).toEqual({ page: 'dictation', tab: 'options', row: 'dictation.mic' });
    expect(first('听写历史', 'zh-Hans')).toEqual({ page: 'dictation', tab: 'history', row: 'dictation.history_saved' });
    expect(first('relay address', 'en')).toMatchObject({ page: 'phone', tab: 'options' });
    expect(results('turn off dictation', 'en').flatMap((g) => g.hits.map((h) => h.entry.id))).toContain('general.feature.dictation');
  });
});
