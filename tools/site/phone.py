"""The phone in the Remote Control section, drawn as live HTML: the app's own layout (apps/ios, Keys/ and Model/Deck.swift) with the
computer's picture on top, four rows of keys, the modifiers and Talk. Captions are what the app prints
on its keys for a Windows computer (KeySlot.detail): the shortcut under the icon, the long one in narrower letters.
"""
_S = lambda p: f'<svg class="i" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{p}</svg>'
TAB = '<rect x="3.5" y="5" width="17" height="14" rx="3"/><path d="M3.5 9.6h17"/>'
GLYPH = {k: _S(v) for k, v in {
    "paste": '<path d="M9 5H7.5a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h9a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2H15"/><rect x="9" y="3.4" width="6" height="3.4" rx="1.3"/>',
    "cut": '<circle cx="6.6" cy="7.2" r="2.4"/><circle cx="6.6" cy="16.8" r="2.4"/><path d="M8.7 8.4 19 16.6M8.7 15.6 19 7.4"/>',
    "redo": '<path d="m15 5.5 4 4-4 4"/><path d="M19 9.5H10a5 5 0 0 0 0 10h2.5"/>', "undo": '<path d="m9 5.5-4 4 4 4"/><path d="M5 9.5h9a5 5 0 0 1 0 10h-2.5"/>',
    "all": '<path d="M4.5 6v12M19.5 6v12M8.5 9h7M8.5 12h7M8.5 15h4.5"/>',
    "switch": '<rect x="8" y="6" width="8" height="12" rx="2.2"/><path d="M4.5 9.2v5.6M19.5 9.2v5.6"/>',
    "tasks": '<rect x="4" y="5" width="7" height="6" rx="1.6"/><rect x="4" y="14" width="7" height="5" rx="1.6"/><rect x="14" y="5" width="6" height="14" rx="1.6"/>',
    "tabl": TAB + '<path d="m13.2 12-2.4 2.3 2.4 2.3"/>', "tabr": TAB + '<path d="m10.8 12 2.4 2.3-2.4 2.3"/>', "tabn": TAB + '<path d="M12 12v4.6M9.7 14.3h4.6"/>', "tabx": TAB + '<path d="m10.3 12.6 3.4 3.4m0-3.4-3.4 3.4"/>',
    "find": '<path d="M12 20H7.5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v3.5"/><circle cx="15.2" cy="14.8" r="2.9"/><path d="m17.4 17 2.6 2.6"/>',
    "tab": '<path d="M19 6.5v11M5 12h10M11.5 8.2l3.8 3.8-3.8 3.8"/>', "backtab": '<path d="M5 6.5v11M19 12H9M12.5 8.2 8.7 12l3.8 3.8"/>',
    "space": '<path d="M5 10.5v4h14v-4"/>', "del": '<path d="M9.2 6H18a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H9.2L4.4 12z"/><path d="m11.8 10 4 4m0-4-4 4"/>', "ret": '<path d="M19 6v4.5a2.5 2.5 0 0 1-2.5 2.5H5.5M9.2 9.3 5.5 13l3.7 3.7"/>',
    "updown": '<path d="M8 18.5v-13M5 8.5l3-3 3 3M16 5.5v13M13 15.5l3 3 3-3"/>', "left": '<path d="m14 7-5 5 5 5"/>', "right": '<path d="m10 7 5 5-5 5"/>', "k": '<path d="M8.5 6v12M16 6l-7.5 7M11.5 10.5 16 18"/>', "c": '<path d="M16.5 8.6a5 5 0 1 0 0 6.8"/>',
}.items()}


def phone(t, icon, screen):
    g = lambda n: GLYPH.get(n) or icon(n)
    same = lambda *ks: [(a, x, x) for a, x in ks]      # a shortcut reads the same in both languages
    ar = lambda d: f'<svg class="ar" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="{d}"/></svg>'
    arrow = lambda x: x.replace("←", ar("M21 12H4M10 6l-6 6 6 6")).replace("→", ar("M3 12h17M14 6l6 6-6 6"))      # drawn: the two came from different fonts
    rows = [
        same(("copy", "Ctrl+C"), ("paste", "Ctrl+V"), ("cut", "Ctrl+X"), ("undo", "Ctrl+Z"), ("redo", "Ctrl+Y"), ("all", "Ctrl+A")),
        same(("switch", "Alt+Tab"), ("tasks", "Win+Tab"), ("left", "Alt+←"), ("right", "Alt+→"), ("tabl", "Ctrl+Shift+Tab"), ("tabr", "Ctrl+Tab")),
        same(("find", "Ctrl+F"), ("k", "Ctrl"), ("search", "Win"), ("c", "Ctrl+Shift"), ("tabn", "Ctrl+T"), ("tabx", "Ctrl+W")),
        [("snap", "截图", "Snap"), ("text-viewfinder", "截图取字", "Copy Text"), ("languages", "翻译", "Translate"), ("cards", "卡片", "Cards"), *same(("refresh", "Ctrl+R"), ("backtab", "Shift+Tab"))],
    ]
    keys = "".join(f'<i{" class=b" if n == 3 and k < 4 else ""}>{g(a)}<small{" class=n" if len(e) > 12 else ""}>{arrow(t(z, e))}</small></i>' for n, r in enumerate(rows) for k, (a, z, e) in enumerate(r))
    return f"""
      <div class="phone dev inky" id="phone" role="group" aria-label="{t('iPhone 上的 Blurt：上面是电脑屏幕，下面是按键', 'Blurt on an iPhone: the computer’s screen above the keys')}">
        <div class="glass">
          <div class="stat" aria-hidden="true"><b>10:24</b><svg viewBox="0 0 58 14" fill="currentColor"><rect x="0" y="8" width="3" height="5" rx="1"/><rect x="4.6" y="5.6" width="3" height="7.4" rx="1"/><rect x="9.2" y="3" width="3" height="10" rx="1"/><rect x="13.8" y=".6" width="3" height="12.4" rx="1"/><rect x="30.5" y="1.5" width="22" height="11" rx="3.4" fill="none" stroke="currentColor" stroke-opacity=".5"/><rect x="32.3" y="3.3" width="16" height="7.4" rx="1.9"/><rect x="54" y="5" width="1.8" height="4" rx=".9" opacity=".5"/></svg></div>
          <div class="see" data-see aria-hidden="true"><div class="pc mini" data-pc>{screen}</div></div>
          <div class="tp" data-tp><i data-dot></i><span>{t('在这里滑动可移动指针，<br>轻点以点按', 'Swipe to move the pointer.<br>Tap to click.')}</span></div>
          <div class="kp">
            <div class="tb"><i>{icon('sliders')}</i><b>{t('常用', 'Main')}</b><span>{t('字母', 'Letters')}</span><span>{t('符号', 'Symbols')}</span><span>{t('更多', 'More')}</span><i>{g('updown')}</i><button type="button" class="eye" data-eye aria-pressed="true" aria-label="{t('在手机上显示电脑屏幕', 'Show the computer’s screen on the phone')}">{icon('screen')}</button><i>{icon('keyboard')}</i></div>
            {keys}
            <div class="dock-k"><i>Ctrl</i><i class="wn"><u></u><u></u><u></u><u></u></i><i>Alt</i><i>Shift</i><i>{g('tab')}</i><i>Esc</i><i class="sp">{g('space')}</i><i>{g('del')}</i><i class="rt">{g('ret')}</i><button type="button" class="ptt" data-ptt aria-label="{t('按住说话', 'Hold to talk')}">{icon('mic')}<small>{t('说话', 'Talk')}</small></button></div>
          </div>
        </div>
      </div>"""
