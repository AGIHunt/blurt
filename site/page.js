/* Written by tools/site/build.py from main.js. Don't edit it here. */
(() => {
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)], root = document.documentElement, zh = root.lang.startsWith('zh');
const SAY = { fn: [''] }, cap = { dataset: {} };
root.style.setProperty('--px', 1 / devicePixelRatio + 'px');
{
  const u = navigator.userAgent, phone = /iPhone|iPad|Android/.test(u) || /Macintosh/.test(u) && navigator.maxTouchPoints > 1, os = phone ? 'phone' : /Windows/.test(u) ? 'win' : /Linux|X11/.test(u) ? 'linux' : '';
  if (os) root.classList.add('os-' + os);
  if (os === 'win') SAY.fn[0] += zh ? ' · 右 Alt' : ' · Right Alt';           // the pad says fn
  if (os === 'win' || os === 'linux') {                                    // the keys on this page are the Mac's; name this computer's own
    const fn = os === 'win' ? (zh ? '右\u00a0Alt' : 'Right\u00a0Alt') : (zh ? '听写键' : 'the dictation key'), swap = s => s.replace(/⌥⇧/g, '⌥').replace(/⌥(?=[A-Z])/g, 'Alt+Shift+').replace(/⌥/g, 'Alt+Shift').replace(/⌘↩/g, 'Ctrl+Enter').replace(/⌘/g, 'Ctrl').replace(/⇧/g, 'Shift').replace(/\bfn\b/g, fn);
    const t = document.createTreeWalker($('main'), NodeFilter.SHOW_TEXT); while (t.nextNode()) { const n = t.currentNode; if (n.parentElement.closest('.specs,.keep,[data-os]')) continue; const v = !zh && os === 'linux' && n.data === 'fn' ? 'Dictation key' : swap(n.data); if (v !== n.data) n.data = v } for (const k in cap.dataset) cap.dataset[k] = swap(cap.dataset[k]);
  }
  if (os) $$('[data-dl]').forEach(a => {
    const l = $('span', a), say = t => { $('.toast')?.remove(); const p = document.createElement('p'); p.className = 'toast'; p.setAttribute('role', 'status'); document.body.append(p); p.textContent = t; setTimeout(() => p.remove(), 9000) }; l.textContent = a.dataset[os]; a.href = { win: '/windows', linux: '/linux', phone: ($('#more') ? '' : $('.brand').getAttribute('href')) + '#more' }[os];
    if (phone) a.addEventListener('click', async e => { e.preventDefault(); const url = location.origin + location.pathname; try { if (navigator.share) await navigator.share({ title: document.title, url }); else { await navigator.clipboard.writeText(url); say(a.dataset.copied) } } catch (x) { if (x.name !== 'AbortError') say(a.dataset.manual) } });
  });
}
})();
