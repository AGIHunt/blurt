// appstyles.ts against the Mac's cases (tests/fixtures/dictation_style_apps.json; DictationStyleAppsTests.swift).
import { describe, expect, it } from 'vitest';
import fixture from '../../../../tests/fixtures/dictation_style_apps.json';
import { choose, effective, inherited, rows, setApp, stem } from './appstyles';

const F = fixture as any;
const off = (p: string | null) => (p === 'off' ? 'off' : undefined);

describe('style by app', () => {
  it.each(F.rows as any[])('lists: $case', (c) => {
    expect(rows(c.used, c.styles, c.kept, c.added)).toEqual({ shown: c.shown, more: c.more });
  });
  it.each(F.effective as any[])('in effect: $case', (c) => {
    expect(effective({ styles: c.styles, polish: off(c.polish) })).toEqual(c.want);
  });
  it.each(F.set as any[])('an app: $case', (c) => {
    expect(setApp(c.style, c.app, { styles: c.styles, polish: off(c.polish) })).toEqual({ styles: c.want, polish: off(c.want_polish) });
  });
  it.each(F.choose as any[])('the default: $case', (c) => {
    expect(choose(c.style, c.styles)).toEqual({ styles: c.want, polish: off(c.want_polish) });
  });

  it('names the style an app has without one of its own', () => {
    const notes = { category: 'notes', terminal: false } as const;
    const term = { category: 'code', terminal: true } as const;
    expect(inherited(notes, {})).toBe('auto');
    expect(inherited(term, {})).toBe('light');
    expect(inherited(notes, { default: 'structured' })).toBe('structured');
    expect(inherited(term, { default: 'structured' })).toBe('structured');
    expect(inherited(term, { code: 'auto' })).toBe('auto');
    expect(inherited(notes, { notes: 'verbatim', default: 'light' })).toBe('verbatim');
  });

  it('reads apps by their executable', () => {
    expect(stem('C:\\Program Files\\Slack\\slack.exe')).toBe('slack');
    expect(stem('/usr/bin/Code')).toBe('code');
    expect(setApp('light', 'code', { styles: { apps: { 'Code.exe': 'structured' } }, polish: undefined }).styles).toEqual({ apps: { code: 'light' } });
  });
});
