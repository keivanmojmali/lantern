// The settings drawer: the gear right of the zoom control in the title bar, or Lantern ▸ Settings… (⌘,).
// Native owns every value. The drawer shows what native last sent (Lantern.setSettings / setTheme), posts a change and
// applies it at once, and native sends the saved value back. New settings go here as one more section.
const Drawer = (() => {
  const st = { open: false, theme: 'system', themes: [], wrap: 'off', diffView: 'unified', diffWhitespace: 'show' };
  const box = () => document.getElementById('settings');

  function section(title, ...kids) { return U.el('section', { class: 'sd-sec' }, U.el('h3', {}, title), ...kids); }
  function row(label, hint, control) {
    return U.el('div', { class: 'sd-row' }, U.el('div', { class: 'sd-label' }, label, hint ? U.el('small', {}, hint) : ''), control);
  }
  function button(cls, attrs, kids, click) {
    const b = U.el('button', { class: cls, ...attrs }, ...kids);
    b.addEventListener('click', click);
    return b;
  }
  function toggle(name, on, click) {
    return button('sd-switch' + (on ? ' on' : ''), { role: 'switch', 'aria-checked': String(on), 'aria-label': name, 'data-k': name }, [U.el('i')], click);
  }
  function seg(name, options, value, pick) {
    return U.el('div', { class: 'sd-seg', role: 'radiogroup', 'aria-label': name, 'data-k': name },
      ...options.map(([v, label]) => button(v === value ? 'on' : '', { role: 'radio', 'aria-checked': String(v === value), 'data-v': v }, [label], () => pick(v))));
  }
  /** A small picture of the theme in its own colors: its id on an element picks its palette (themes.css). */
  function swatch(t) {
    const half = id => U.el('span', { 'data-palette': id }, U.el('i'));
    return U.el('span', { class: 'sd-sw' }, ...(t.id === 'system' ? [half('light'), half('dark')] : [half(t.id)]));
  }

  function render() {
    const b = box(); if (!b) return;
    // a redraw must not drop the keyboard focus on the control just used
    const ae = b.contains(document.activeElement) ? document.activeElement : null;
    const focusKey = ae ? (ae.dataset.id || '') + '|' + (ae.closest('[data-k]') || ae).dataset.k + '|' + (ae.dataset.v || '') : null;
    b.classList.toggle('open', st.open);
    b.setAttribute('aria-hidden', String(!st.open));
    b.inert = !st.open;
    b.replaceChildren(
      U.el('div', { class: 'sd-head' }, 'Settings', button('sd-x', { title: 'Close (Esc)', 'aria-label': 'Close' }, ['×'], close)),
      U.el('div', { class: 'sd-body' },
        section('Theme', U.el('div', { class: 'sd-themes', role: 'radiogroup', 'aria-label': 'Theme' },
          ...st.themes.map(t => button('sd-theme' + (t.id === st.theme ? ' on' : ''), { role: 'radio', 'aria-checked': String(t.id === st.theme), 'data-id': t.id },
            [swatch(t), U.el('span', { class: 'sd-name' }, t.name)], () => pickTheme(t.id))))),
        section('Code',
          row('Wrap long lines', 'Code blocks and diffs. ⌥⌘Z', toggle('wrap', st.wrap === 'on', () => set('wrap', st.wrap === 'on' ? 'off' : 'on')))),
        section('Git review',
          row('Layout', '', seg('diffView', [['unified', 'Unified'], ['split', 'Split']], st.diffView, v => set('diffView', v))),
          row('Hide whitespace', 'Ignore whitespace-only changes (git diff -w)',
            toggle('diffWhitespace', st.diffWhitespace === 'hide', () => set('diffWhitespace', st.diffWhitespace === 'hide' ? 'show' : 'hide'))))));
    if (focusKey && st.open) {
      const again = [...b.querySelectorAll('button')].find(x => (x.dataset.id || '') + '|' + (x.closest('[data-k]') || x).dataset.k + '|' + (x.dataset.v || '') === focusKey);
      if (again) again.focus({ preventScroll: true });
    }
  }

  /** A web-writable setting (Sources/Shared/Settings.swift): shown at once, saved by native, which sends it back. */
  function set(k, v) {
    st[k] = v;
    if (k === 'wrap') document.documentElement.dataset.wrap = v;
    else V.setPrefs(st);
    render();
    U.post({ t: 'setting', k, v });
  }
  /** Themes go through native: it also sets the window's appearance (title bar, scrollbars). */
  function pickTheme(id) { st.theme = id; render(); U.post({ t: 'theme', id }); }

  function open() { st.open = true; render(); const on = box().querySelector('.sd-theme.on'); if (on) on.focus({ preventScroll: true }); }
  function close() { if (!st.open) return; st.open = false; render(); }
  function toggleOpen() { if (st.open) close(); else open(); }

  // Esc or a click anywhere else closes it. The gear is native, so its clicks never reach the page.
  document.addEventListener('keydown', e => { if (st.open && e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); } }, true);
  document.addEventListener('mousedown', e => { if (st.open && !box().contains(e.target)) close(); }, true);

  return {
    toggle: toggleOpen, close,
    isOpen: () => st.open,
    settings(v) { st.wrap = v.wrap === 'on' ? 'on' : 'off'; st.diffView = v.diffView === 'split' ? 'split' : 'unified'; st.diffWhitespace = v.diffWhitespace === 'hide' ? 'hide' : 'show'; render(); },
    theme(t, list) { st.theme = t && typeof t.id === 'string' ? t.id : 'system'; if (Array.isArray(list)) st.themes = list; render(); },
  };
})();
