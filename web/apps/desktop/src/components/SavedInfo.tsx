// Settings → Dictation → Saved info (常用信息; the Mac's Settings/DictationSavedInfo.swift): an address, a mailbox, a number
// kept under a name and typed when the name is said. One row each (the name, its content under it), Edit… and Remove
// behind ⋯; Add… and Edit… are one small sheet. Removing is undone from the line it leaves, or with Ctrl+Z. The file, what
// is matched and where the content goes in: src-tauri dictation/saved.rs.
import { useEffect, useRef, useState } from 'react';
import { Icon } from '@blurt/icons';
import { api, type SavedItem } from '../api';
import { isImeKey } from '../ime';
import { Group, S } from '../settings/kit';
import { inField } from '../util';
import { Sheet } from './AgentsSettings';
import { Menu, type MenuAt } from './Menu';
import './dictation-extras.css';

export function SavedInfo({ off }: { off: boolean }) {
  const [items, setItems] = useState<SavedItem[] | null>(null);
  const [editing, setEditing] = useState<SavedItem | null>(null);
  const [menu, setMenu] = useState<{ item: SavedItem; at: MenuAt } | null>(null);
  const [gone, setGone] = useState<{ item: SavedItem; at: number } | null>(null);
  const [error, setError] = useState('');
  useEffect(() => void api.savedInfo().then(setItems, () => setItems([])), []);
  useEffect(() => {
    if (!gone) return;
    const h = setTimeout(() => setGone(null), 8000);
    const key = (e: KeyboardEvent) => {
      if (!(e.ctrlKey || e.metaKey) || e.shiftKey || e.key.toLowerCase() !== 'z' || inField(e.target)) return;
      e.preventDefault();
      e.stopPropagation();
      void undo();
    };
    window.addEventListener('keydown', key, true);
    return () => {
      clearTimeout(h);
      window.removeEventListener('keydown', key, true);
    };
  }, [gone]);

  const remove = async (i: SavedItem) => {
    const r = await api.savedInfoRemove(i.id);
    if (!r.ok) return setError(S('dictation.saved.unreadable'));
    setItems(r.items);
    setGone({ item: i, at: r.at ?? 0 });
  };
  const undo = async () => {
    if (!gone) return;
    setGone(null);
    const r = await api.savedInfoPut(gone.item, gone.at);
    if (r.ok) setItems(r.items);
  };
  /** null: stored; else what is wrong, for the line under the name */
  const save = async (i: SavedItem): Promise<string | null> => {
    const r = await api.savedInfoPut(i);
    if (!r.ok) return r.code === 'empty' ? '' : S(`dictation.saved.${r.code}`);
    setItems(r.items);
    setGone(null);
    setError('');
    return null;
  };

  return (
    <Group id="dictation.saved" footer={items?.length ? S('dictation.saved.note') : undefined}
      accessory={<button className="st-small" disabled={off} onClick={() => setEditing({ id: crypto.randomUUID(), name: '', text: '' })}>{S('dictation.saved.add')}</button>}>
      <div className={`st-set ${off ? 'off' : ''}`} inert={off}>
        {items && !items.length && !gone && <p className="da-none">{S('dictation.saved.none')}</p>}
        {items?.map((i) => (
          <div key={i.id} className="st-row da-saved" data-testid="saved-info" onDoubleClick={() => setEditing(i)}
            onContextMenu={(e) => {
              e.preventDefault();
              setMenu({ item: i, at: { x: e.clientX, y: e.clientY } });
            }}>
            <div className="st-text">
              <div className="da-name">{i.name}</div>
              <div className="st-detail da-name">{i.text.split(/\s*\n\s*/).join(' ')}</div>
            </div>
            <div className="st-ctl">
              <button className="link st-more" aria-label={S('dictation.saved.more', i.name)} title={S('dictation.saved.more', i.name)}
                onClick={(e) => setMenu({ item: i, at: { x: 0, y: 0, anchor: e.currentTarget, align: 'end' } })}>
                <Icon name="more" size={14} />
              </button>
            </div>
          </div>
        ))}
      </div>
      {gone && (
        <div className="st-row da-gone" role="status">
          <span className="st-detail">{S('dictation.saved.removed', gone.item.name)}</span>
          <button type="button" className="st-link" onClick={undo}>{S('dictation.saved.undo')}</button>
        </div>
      )}
      {error && <p className="st-foot st-warn">{error}</p>}
      {menu && (
        <Menu at={menu.at} label={S('dictation.saved.more', menu.item.name)} onClose={() => setMenu(null)}
          entries={[
            { label: S('dictation.saved.edit'), run: () => setEditing(menu.item) },
            { kind: 'separator' },
            { label: S('dictation.saved.remove'), danger: true, run: () => void remove(menu.item) },
          ]} />
      )}
      {editing && <SavedSheet item={editing} isNew={!items?.some((i) => i.id === editing.id)} save={save} close={() => setEditing(null)} />}
    </Group>
  );
}

/** Add or edit one: its name and its text. Enter saves from the name; the text may have lines of its own (Ctrl+Enter). */
function SavedSheet({ item, isNew, save, close }: { item: SavedItem; isNew: boolean; save: (i: SavedItem) => Promise<string | null>; close: () => void }) {
  const [name, setName] = useState(item.name);
  const [text, setText] = useState(item.text);
  const [problem, setProblem] = useState('');
  const nameRef = useRef<HTMLInputElement>(null);
  const ready = !!name.trim() && !!text.trim();
  const title = S(isNew ? 'dictation.saved.title.add' : 'dictation.saved.title.edit');
  const submit = async () => {
    if (!ready) return;
    const p = await save({ ...item, name, text });
    if (p === null) return close();
    setProblem(p);
    nameRef.current?.focus();
  };
  const enter = (e: React.KeyboardEvent, also: boolean) => {
    if (e.key !== 'Enter' || isImeKey(e) || !(also || e.ctrlKey || e.metaKey)) return;
    e.preventDefault();
    void submit();
  };
  return (
    <Sheet label={title} close={close} width={460}>
      <div data-testid="saved-info-sheet">
        <div className="st-sheet-title">{title}</div>
        <div className="st-detail">{S('dictation.saved.note')}</div>
        <div className="cs-form da-form">
          <label className="cs-l" htmlFor="saved-name">{S('dictation.saved.name')}</label>
          <div className="cs-f">
            <input id="saved-name" ref={nameRef} className="st-field" autoFocus={isNew} autoComplete="off" spellCheck={false} value={name}
              placeholder={S('dictation.saved.name.placeholder')} aria-invalid={!!problem}
              onChange={(e) => (setName(e.target.value), setProblem(''))} onKeyDown={(e) => enter(e, true)} />
            {problem && <span className="st-detail st-warn" role="alert">{problem}</span>}
          </div>
          <label className="cs-l" htmlFor="saved-text">{S('dictation.saved.text')}</label>
          <div className="cs-f">
            <textarea id="saved-text" className="st-field da-text" autoFocus={!isNew} spellCheck={false} value={text}
              rows={Math.min(6, Math.max(2, text.split('\n').length))} placeholder={S('dictation.saved.text.placeholder')}
              onChange={(e) => setText(e.target.value)} onKeyDown={(e) => enter(e, false)} />
          </div>
        </div>
        <div className="st-ctl st-sheet-foot">
          <button onClick={close}>{S('dictation.saved.cancel')}</button>
          <button className="primary" disabled={!ready} onClick={submit}>{S('dictation.saved.save')}</button>
        </div>
      </div>
    </Sheet>
  );
}
