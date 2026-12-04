// Git review, laid out like an editor's source-control diff: the changed files as a folder tree on the left (or the
// comment list), every file's diff on the right in unified or split layout. A switch picks what to show: All code (the
// working tree, the default), Committed, or Pushed. Native runs git (Sources/App/Git.swift) and pushes data in; this file
// renders it and keeps the user's line comments, their reply threads and the viewed marks. Pure helpers: diff.js (D).
const V = (() => {
  /** Above this many changed lines a file is shown without syntax highlighting (highlighting is per line and slow). */
  const NO_HIGHLIGHT_LINES = 6000;
  /** Above this many changed lines a file gets no word-level highlights (each changed pair is compared token by token). */
  const NO_WORD_DIFF_LINES = 4000;
  /** How long a jumped-to file or comment glows. */
  const GLOW_MS = 4700;
  /** A file header this close below the toolbar counts as the current file (for n / p, v and the tree highlight). */
  const FILE_STEP_SLOP = 4;
  /** After a jump to a file, the scroll spy waits this long (the smooth scroll passes other files on its way). */
  const JUMP_SETTLE_MS = 900;
  /** Tree indentation per folder level, in pixels. */
  const TREE_INDENT = 12;
  /** Dragging the file tree wider stops at this share of the review, so the diff keeps room. */
  const TREE_MAX_SHARE = 0.5;
  /** A wheel event in lines (deltaMode 1) is this many pixels: one diff row. */
  const WHEEL_LINE_PX = 18;
  /** The toolbar button that hides and shows the file tree: a window with a sidebar. */
  const TREE_ICON = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true">' +
    '<rect x="1.5" y="2.5" width="13" height="11" rx="1.5"/><path d="M6 2.5v11"/></svg>';
  const CLAUDE = 'claude', YOU = 'you';
  const SCOPE_LABEL = { all: 'All code', committed: 'Committed', pushed: 'Pushed' };
  const SCOPE_TITLE = {
    all: 'Everything on the branch, committed or not, new files included',
    committed: 'Only what is committed on the branch',
    pushed: 'Only what is pushed to the remote branch',
  };
  const STATUS_LETTER = { added: 'A', deleted: 'D', renamed: 'R', modified: 'M', untracked: 'U' };
  const STATUS_NAME = { added: 'added', deleted: 'deleted', renamed: 'renamed', modified: 'modified', untracked: 'new, not tracked by git yet' };

  /** The user's diff preferences. Native sends them (Lantern.setSettings); the settings drawer (settings.js) changes them. */
  const prefs = { diffView: 'unified', diffWhitespace: 'show' };

  const $ = id => document.getElementById(id);
  const list = () => $('rvl'), pane = () => $('rvd');
  const rid = () => Math.random().toString(36).slice(2, 10);
  const now = () => Date.now() / 1000;
  const thread = n => n.replies || [];
  const firstLine = s => String(s || '').split('\n')[0];
  const plural = (n, w) => n + ' ' + w + (n === 1 ? '' : 's');
  const replies = n => n === 1 ? '1 reply' : n + ' replies';
  const openNotes = p => p.notes.filter(n => !n.resolved);
  const lineLabel = n => n.startLine != null && n.startSide === n.side && n.startLine !== n.line
    ? Math.min(n.startLine, n.line) + '–' + Math.max(n.startLine, n.line) : String(n.line);
  const stat = (a, d) => U.el('span', { class: 'rv-st' }, a ? U.el('i', { class: 'a' }, '+' + a) : '', d ? U.el('i', { class: 'd' }, '−' + d) : '');
  const glow = el => { el.classList.remove('glow'); void el.offsetWidth; el.classList.add('glow'); setTimeout(() => el.classList.remove('glow'), GLOW_MS); };
  const data = p => p.cache.get(p.scope);
  /** A file's "Viewed" key, worked out once per parsed file (it hashes the whole diff). */
  const keyOf = f => f._k || (f._k = D.fileKey(f));
  const sectionOf = path => [...pane().querySelectorAll('.rv-f')].find(s => s.dataset.path === path) || null;

  const langOf = path => { const l = D.langFor(path); return l && window.hljs && hljs.getLanguage(l) ? l : null; };
  const hl = (code, lang) => {
    if (!lang) return U.esc(code);
    try { return hljs.highlight(code, { language: lang, ignoreIllegals: true }).value; } catch (e) { return U.esc(code); }
  };

  // ───────── saving ─────────
  /** Send the review state to native (it saves it and keeps any replies Claude added meanwhile). */
  function save(p, submitted = false) {
    p.submitted = submitted && p.notes.length > 0;
    U.post({ t: 'reviewState', path: p.path, notes: p.notes, filesSeen: [...p.filesSeen], submitted: p.submitted });
    if (S.active === p.path) renderList(p);
  }

  // ───────── left column: header, scope switch, file tree or comments ─────────
  function renderList(p) {
    const box = list(); if (!box) return;
    const old = box.querySelector('.rv-items'), top = old ? old.scrollTop : 0;
    const info = [plural(p.ahead, 'commit')];
    if (p.ahead && p.unpushed) info.push(p.pushed ? p.unpushed + ' not pushed' : 'not pushed');
    if (p.wip) info.push(plural(p.wip, 'uncommitted file'));
    const head = U.el('div', { class: 'rv-head' },
      U.el('div', { class: 'rv-repo', title: p.repo }, U.basename(p.repo)),
      U.el('div', { class: 'rv-br', title: p.branch + ' vs ' + p.base }, p.branch, U.el('span', {}, ' vs ' + p.base)),
      U.el('div', { class: 'rv-info', title: p.pushed ? 'Pushed to ' + p.pushed : 'Not pushed yet' }, info.join(' · ')),
      p.baseNote ? U.el('div', { class: 'rv-note' }, p.baseNote) : '');

    const scopes = U.el('div', { class: 'rv-scope', role: 'tablist' }, ...D.SCOPES.map(s => {
      const b = U.el('button', { class: 'rv-sc' + (p.scope === s ? ' on' : ''), title: SCOPE_TITLE[s], 'data-scope': s }, SCOPE_LABEL[s]);
      b.addEventListener('click', () => setScope(p, s));
      return b;
    }));

    const d = data(p), files = d && d.files ? d.files : [], open = openNotes(p).length;
    const tab = (id, label, count) => {
      const b = U.el('button', { class: 'rv-tab' + (p.side === id ? ' on' : '') }, label, count ? U.el('span', { class: 'rv-n' }, count) : '');
      b.addEventListener('click', () => { p.side = id; renderList(p); });
      return b;
    };
    const tabs = U.el('div', { class: 'rv-tabs' }, tab('files', 'Files', files.length), tab('comments', 'Comments', open));
    const items = p.side === 'comments' ? commentItems(p) : treeItems(p, d);

    const seen = files.filter(f => p.filesSeen.has(keyOf(f))).length, n = p.notes.length;
    const progress = (files.length ? seen + ' of ' + plural(files.length, 'file') + ' viewed' : '') +
      (n ? (files.length ? ' · ' : '') + plural(n, 'comment') + (open < n ? ' (' + open + ' open)' : '') : '');
    const foot = U.el('div', { class: 'rv-foot' }, U.el('div', { class: 'rv-prog' }, progress));
    if (n) {
      const done = U.el('button', { class: 'ask-send' + (p.submitted ? ' done' : '') }, p.submitted ? 'Done ✓ Claude can read them' : 'Done — send to Claude');
      done.addEventListener('click', () => save(p, true));
      foot.append(done);
    }
    box.replaceChildren(head, scopes, tabs, items, foot);
    items.scrollTop = top;
  }

  /** The changed files as a folder tree. Click a file to scroll to it; click a folder to fold it. */
  function treeItems(p, d) {
    const items = U.el('div', { class: 'rv-items rv-tree' });
    const empty = t => { items.append(U.el('div', { class: 'rv-empty' }, t)); return items; };
    if (!d) return empty('Loading…');
    if (d.error) return empty(d.error);
    if (!d.files.length) return empty(emptyText(p));
    const byPath = new Map(d.files.map(f => [f.path, f])), notesOn = new Map();
    for (const n of openNotes(p)) notesOn.set(n.file, (notesOn.get(n.file) || 0) + 1);
    const pad = depth => 'padding-left: ' + (8 + depth * TREE_INDENT) + 'px';
    const walk = (node, depth) => {
      for (const dir of node.dirs) {
        const shut = p.treeFold.has(dir.path);
        const row = U.el('div', { class: 'tr tr-d' + (shut ? ' shut' : ''), style: pad(depth), title: dir.path },
          U.el('span', { class: 'tr-c' }, '›'), U.el('span', { class: 'tr-n' }, dir.name));
        row.addEventListener('click', () => { shut ? p.treeFold.delete(dir.path) : p.treeFold.add(dir.path); renderList(p); });
        items.append(row);
        if (!shut) walk(dir, depth + 1);
      }
      for (const leaf of node.files) {
        const f = byPath.get(leaf.path), seen = p.filesSeen.has(keyOf(f)), c = notesOn.get(f.path) || 0;
        const title = (f.status === 'renamed' ? f.old + ' → ' : '') + f.path + ' (' + STATUS_NAME[f.status] + (seen ? ', viewed' : '') + ')';
        const row = U.el('div', { class: 'tr tr-f st-' + f.status + (seen ? ' seen' : '') + (p.curPath === f.path ? ' on' : ''), style: pad(depth), title, 'data-path': f.path },
          U.el('span', { class: 'tr-c' }, seen ? '✓' : ''),
          U.el('span', { class: 'tr-n' }, leaf.name),
          c ? U.el('span', { class: 'tr-cc', title: plural(c, 'open comment') }, '💬' + c) : '',
          stat(f.add, f.del),
          U.el('span', { class: 'tr-s' }, STATUS_LETTER[f.status]));
        row.addEventListener('click', () => scrollToFile(p, f.path));
        items.append(row);
      }
    };
    walk(D.fileTree(d.files.map(f => f.path)), 0);
    return items;
  }

  /** What an empty view says, per scope. */
  function emptyText(p) {
    const ws = prefs.diffWhitespace === 'hide' ? ' (whitespace changes are hidden)' : '';
    if (p.scope === 'pushed') return (p.pushed ? 'The pushed branch changes no files' + ws + '.' : 'Nothing on this branch has been pushed yet.');
    if (p.scope === 'committed') return p.ahead ? 'The commits on this branch change no files' + ws + '.'
      : 'Nothing is committed on this branch yet.' + (p.wip ? ' All code shows the uncommitted changes.' : '');
    return 'No changes on this branch' + ws + '.';
  }

  /** Every comment in the review, open ones first, then the resolved ones. */
  function commentItems(p) {
    const items = U.el('div', { class: 'rv-items' });
    if (!p.notes.length) {
      items.append(U.el('div', { class: 'rv-empty' }, 'No comments yet. Select code in the diff and press Comment, or click a line number (shift-click a second one for a range).'));
      return items;
    }
    const pos = n => D.SCOPES.indexOf(D.noteScope(n));
    const sorted = [...p.notes].sort((a, b) => pos(a) - pos(b) || a.file.localeCompare(b.file) || a.line - b.line);
    const row = n => {
      const t = thread(n), last = t[t.length - 1];
      const r = U.el('div', { class: 'rn' + (n.resolved ? ' res' : '') + (D.noteScope(n) === p.scope ? ' here' : '') },
        U.el('div', { class: 'rn-f' }, n.file + ':' + lineLabel(n)),
        U.el('div', { class: 'rn-t' }, firstLine(n.text)),
        U.el('div', { class: 'rn-m' }, [SCOPE_LABEL[D.noteScope(n)], t.length ? replies(t.length) : ''].filter(Boolean).join(' · '),
          last && last.by === CLAUDE && !n.resolved ? U.el('span', { class: 'rn-cl' }, 'Claude replied') : ''));
      r.addEventListener('click', () => showNote(p, n));
      return r;
    };
    const open = sorted.filter(n => !n.resolved), done = sorted.filter(n => n.resolved);
    open.forEach(n => items.append(row(n)));
    if (done.length) { items.append(U.el('div', { class: 'rv-sec' }, 'Resolved (' + done.length + ')')); done.forEach(n => items.append(row(n))); }
    return items;
  }

  // ───────── choosing what to show ─────────
  /** Ask native for the current scope's diff (once per state of the repo and whitespace setting). */
  function request(p) {
    if (p.asked.has(p.scope)) return;
    p.asked.add(p.scope);
    U.post({ t: 'reviewLoad', path: p.path, scope: p.scope, ws: prefs.diffWhitespace });
  }

  /** Draw the review from scratch: the list, and the diff when it is loaded (else a placeholder until it arrives). */
  function show(p) {
    pane().dataset.path = p.path;
    renderList(p);
    if (data(p)) renderPane(p);
    else pane().replaceChildren(U.el('div', { class: 'rv-loading' }, 'Loading diff…'));
    request(p);
  }

  function setScope(p, s) {
    if (!D.SCOPES.includes(s) || s === p.scope) return;
    p.scope = s; p.curPath = null;
    show(p);
  }

  /** From the comment list: scroll to the comment, switching to the view it was left in when it is not on screen. */
  function showNote(p, n) {
    p.jumpNote = n.id; p.open.add(n.id);
    const s = D.noteScope(n);
    if (pane().querySelector('.cmc[data-id="' + CSS.escape(n.id) + '"]')) { placeNotes(p); revealNote(p); renderList(p); }
    else if (s !== p.scope) setScope(p, s);
    else { p.jumpNote = null; L.toast('That comment is not in this view any more'); }
  }

  function revealNote(p) {
    const id = p.jumpNote; p.jumpNote = null;
    const el = id && pane().querySelector('.cmc[data-id="' + CSS.escape(id) + '"]'); if (!el) return;
    const f = el.closest('.rv-f'); if (f && f.classList.contains('collapsed')) { f.classList.remove('collapsed'); p.fold.set(f.dataset.path, false); }
    el.scrollIntoView({ block: 'center' }); glow(el);
  }

  // ───────── right pane: toolbar and files ─────────
  function toolbar(p, d) {
    const bar = U.el('div', { class: 'rv-bar' });
    const files = d.files || [];
    const tg = U.el('button', { class: 'rv-tg', title: treeTitle(), 'aria-label': 'Toggle the file tree' });
    tg.innerHTML = TREE_ICON;
    tg.addEventListener('click', toggleTree);
    bar.append(tg);
    bar.append(U.el('span', { class: 'rv-sum' }, U.el('b', {}, SCOPE_LABEL[p.scope]),
      files.length ? ' · ' + plural(files.length, 'file') + ' ' : '',
      files.length ? stat(files.reduce((x, f) => x + f.add, 0), files.reduce((x, f) => x + f.del, 0)) : ''));
    return bar;
  }

  function renderPane(p, keepScroll = false) {
    const box = pane(), d = data(p);
    if (!d) return;
    p.pending = false;
    const top = box.scrollTop;
    const frag = document.createDocumentFragment();
    frag.append(toolbar(p, d));
    if (d.error) frag.append(U.el('div', { class: 'rv-loading' }, d.error));
    else if (!d.files.length) frag.append(U.el('div', { class: 'rv-loading' }, emptyText(p)));
    else {
      d.files.forEach(f => frag.append(fileEl(p, f)));
      if (d.truncated) frag.append(U.el('div', { class: 'rv-loading' }, 'This diff is very large and was cut off. Open the rest in your editor or with git.'));
    }
    box.replaceChildren(frag);
    placeNotes(p);
    box.scrollTop = keepScroll ? top : 0;
    if (keepScroll) box.querySelectorAll('.rv-f').forEach(el => restoreSides(p, el));
    if (p.jump) { jumpFile(p, p.jump); p.jump = null; }
    if (p.jumpNote) revealNote(p);
    spy(p);
  }

  const openFile = (p, file, line) => U.post({ t: 'reviewOpenFile', path: p.path, file, line });
  /** The new-side line of a file's first added line (else its first hunk), where Open puts the cursor. */
  const firstChange = f => {
    for (const h of f.hunks) { const l = h.lines.find(x => x.t === '+'); if (l) return l.n; }
    return f.hunks.length ? f.hunks[0].n0 : null;
  };

  /** Tick or untick a file as viewed. A viewed file folds away until its diff changes. */
  function setViewed(p, f, on) {
    const fk = keyOf(f), el = sectionOf(f.path);
    on ? p.filesSeen.add(fk) : p.filesSeen.delete(fk);
    p.fold.delete(f.path);
    if (el) {
      el.classList.toggle('viewed', on); el.classList.toggle('collapsed', on);
      if (!on) restoreSides(p, el);
      const box = el.querySelector('.rv-fv input'); if (box) box.checked = on;
      if (on && el.getBoundingClientRect().top < pane().getBoundingClientRect().top) el.scrollIntoView({ block: 'start' });
    }
    save(p, p.submitted);
  }

  /** One file: a slim header (chevron, path, +/− counts, Viewed) over its diff table. */
  function fileEl(p, f) {
    const viewed = p.filesSeen.has(keyOf(f));
    const folded = p.fold.has(f.path) ? p.fold.get(f.path) : viewed;
    const el = U.el('section', { class: 'rv-f st-' + f.status + (folded ? ' collapsed' : '') + (viewed ? ' viewed' : ''), 'data-path': f.path });
    const dir = f.path.includes('/') ? f.path.slice(0, f.path.lastIndexOf('/') + 1) : '';
    const name = U.el('span', { class: 'rv-fn', title: (f.status === 'renamed' ? f.old + ' → ' : '') + f.path + ' (' + STATUS_NAME[f.status] + ')' },
      f.status === 'renamed' ? U.el('span', { class: 'rv-fd' }, f.old + ' → ') : '',
      dir ? U.el('span', { class: 'rv-fd' }, dir) : '', U.el('span', { class: 'rv-fbase' }, U.basename(f.path)));
    const box = U.el('input', { type: 'checkbox' }); box.checked = viewed;
    const fv = U.el('label', { class: 'rv-fv', title: 'Mark this file as viewed (v): it folds away until it changes again' }, box, 'Viewed');
    fv.addEventListener('click', e => e.stopPropagation());
    box.addEventListener('change', () => setViewed(p, f, box.checked));
    let open = '';
    if (f.status !== 'deleted') {
      open = U.el('button', { class: 'rv-open', title: 'Open in your editor, at the first change' }, 'Open');
      open.addEventListener('click', e => { e.stopPropagation(); openFile(p, f.path, firstChange(f)); });
    }
    const head = U.el('div', { class: 'rv-fh' }, U.el('span', { class: 'rv-car' }, '›'), name, open, stat(f.add, f.del), fv);
    head.addEventListener('click', e => {
      if (e.altKey && f.status !== 'deleted') { openFile(p, f.path, null); return; }
      const folded = el.classList.toggle('collapsed');
      p.fold.set(f.path, folded);
      if (!folded) restoreSides(p, el);
    });
    el.append(head);

    const body = U.el('div', { class: 'rv-fb' });
    if (f.binary) body.append(U.el('div', { class: 'rv-bin' }, 'Binary file not shown'));
    else if (!f.hunks.length) body.append(U.el('div', { class: 'rv-bin' }, f.status === 'renamed' ? 'Renamed without changes' : 'Mode or metadata change only'));
    else {
      if (!f._w && f.add + f.del <= NO_WORD_DIFF_LINES) { f.hunks.forEach(h => D.markWords(h.lines)); f._w = true; }
      if (prefs.diffView === 'split') {
        // each side's longest line, in characters: style.css sizes that half's scrollbar track to fit it
        const w = D.sideWidths(f);
        body.classList.add('sp');
        body.style.setProperty('--cwl', String(w.old)); body.style.setProperty('--cwr', String(w.new));
        body.append(splitTable(f), sideScrollers(p, f, body), splitHandle());
      } else body.append(unifiedTable(f));
    }
    el.append(body);
    return el;
  }

  /** What a comment on this line records. Context lines count as the new side (they exist in both). */
  const info = (f, l) => ({ file: f.path, line: l.t === '-' ? l.o : l.n, side: l.t === '-' ? 'old' : 'new', code: l.s });

  /** Wrap the character ranges `ranges` of root's text in <span class="wd">: the changed words of a changed line. */
  function markRanges(root, ranges) {
    if (!ranges || !ranges.length) return;
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT), texts = [];
    for (let t = walker.nextNode(); t; t = walker.nextNode()) texts.push(t);
    let pos = 0, r = 0;
    for (const t of texts) {
      const start = pos, end = pos + t.data.length, cuts = [];
      pos = end;
      while (r < ranges.length && ranges[r][0] < end) {
        const s = Math.max(ranges[r][0], start), e = Math.min(ranges[r][1], end);
        if (e > s) cuts.push([s - start, e - start]);
        if (ranges[r][1] <= end) r++; else break;
      }
      if (!cuts.length) continue;
      const frag = document.createDocumentFragment(); let at = 0;
      for (const [s, e] of cuts) {
        if (s > at) frag.append(t.data.slice(at, s));
        frag.append(U.el('span', { class: 'wd' }, t.data.slice(s, e)));
        at = e;
      }
      if (at < t.data.length) frag.append(t.data.slice(at));
      t.replaceWith(frag);
    }
  }

  const codeCell = (cls, l, lang) => {
    const td = U.el('td', { class: 'cd' + (cls ? ' ' + cls : '') });
    td.innerHTML = '<span class="sg">' + (l.t === ' ' ? ' ' : l.t) + '</span><span class="tx">' + hl(l.s, lang) + '</span>';
    if (l.w) markRanges(td.lastChild, l.w);
    return td;
  };

  /** The "⋯ N unchanged lines" separator above hunk i (with the function or section git says it is in). */
  function gapRow(f, i, lnCols, span) {
    const h = f.hunks[i], hidden = D.hiddenBefore(f.hunks, i);
    if (!hidden && (i === 0 || !h.ctx)) return null;
    const lns = Array.from({ length: lnCols }, () => U.el('td', { class: 'ln' }));
    return U.el('tr', { class: 'gap' }, ...lns, U.el('td', { class: 'cd', colspan: span },
      U.el('span', { class: 'gap-n' }, hidden ? '⋯ ' + plural(hidden, 'unchanged line') : '⋯'),
      h.ctx ? U.el('span', { class: 'gap-c' }, h.ctx) : ''));
  }

  function unifiedTable(f) {
    const lang = f.add + f.del > NO_HIGHLIGHT_LINES ? null : langOf(f.path);
    const t = U.el('table', { class: 'dt', 'data-cols': 3 });
    f.hunks.forEach((h, i) => {
      const gap = gapRow(f, i, 2, 1); if (gap) t.append(gap);
      for (const l of h.lines) {
        if (l.t === '\\') { t.append(U.el('tr', { class: 'dl nl' }, U.el('td', { class: 'ln' }), U.el('td', { class: 'ln' }), U.el('td', { class: 'cd' }, l.s))); continue; }
        const tr = U.el('tr', { class: 'dl ' + (l.t === '+' ? 'add' : l.t === '-' ? 'del' : 'ctx') });
        const at = info(f, l);
        const o = U.el('td', { class: 'ln o' }, l.o ?? ''), n = U.el('td', { class: 'ln n' }, l.n ?? '');
        o._l = n._l = at; tr._ls = [at];
        tr.append(o, n, codeCell('', l, lang));
        t.append(tr);
      }
    });
    return t;
  }

  function splitTable(f) {
    const lang = f.add + f.del > NO_HIGHLIGHT_LINES ? null : langOf(f.path);
    const t = U.el('table', { class: 'dt split', 'data-cols': 4 });
    t.append(U.el('colgroup', {}, U.el('col', { class: 'c-ln' }), U.el('col', { class: 'c-l' }), U.el('col', { class: 'c-ln' }), U.el('col', { class: 'c-r' })));
    const side = (l, num, kind) => {
      if (!l) return [U.el('td', { class: 'ln em' }), U.el('td', { class: 'cd em' })];
      const cls = l.t === ' ' ? 'ctx' : kind;
      const ln = U.el('td', { class: 'ln ' + (kind === 'del' ? 'o ' : 'n ') + cls }, num);
      ln._l = info(f, l);
      return [ln, codeCell(cls, l, lang)];
    };
    f.hunks.forEach((h, i) => {
      const gap = gapRow(f, i, 1, 3); if (gap) t.append(gap);
      for (const r of D.splitRows(h.lines)) {
        if (r.note) { t.append(U.el('tr', { class: 'dl nl' }, U.el('td', { class: 'ln' }), U.el('td', { class: 'cd', colspan: 3 }, r.note.s))); continue; }
        const tr = U.el('tr', { class: 'dl' + (r.l === r.r ? ' ctx' : ' chg') });
        const [lo, lc] = side(r.l, r.l ? r.l.o : '', 'del'), [rn, rc] = side(r.r, r.r ? r.r.n : '', 'add');
        tr.append(lo, lc, rn, rc);
        tr._ls = r.l === r.r ? [lo._l] : [lo._l, rn._l].filter(Boolean);
        t.append(tr);
      }
    });
    return t;
  }

  // ───────── split view: each half scrolls sideways on its own; the divider is dragged ─────────
  /**
   * A file's two sideways scrollbars, one under each half, pinned to the bottom of the pane while the file is on screen.
   * Scrolling one shifts that half's code (--sxl / --sxr, style.css). The offsets are kept per file, so a live refresh
   * or unfolding the file keeps them.
   */
  function sideScrollers(p, f, body) {
    const bar = U.el('div', { class: 'rv-hs' });
    ['l', 'r'].forEach((s, i) => {
      const sc = U.el('div', { class: 'hs-' + s }, U.el('i'));
      sc.addEventListener('scroll', () => {
        body.style.setProperty(i ? '--sxr' : '--sxl', String(sc.scrollLeft));
        const v = p.hx.get(f.path) || [0, 0]; v[i] = sc.scrollLeft; p.hx.set(f.path, v);
      }, { passive: true });
      bar.append(sc);
    });
    return bar;
  }

  /** Put a file's halves back where they were scrolled to (a folded file's scrollers lose their place). */
  function restoreSides(p, el) {
    const body = el.querySelector('.rv-fb.sp'); if (!body) return;
    const v = p.hx.get(el.dataset.path) || [0, 0];
    body.querySelectorAll('.rv-hs > div').forEach((sc, i) => {
      sc.scrollLeft = v[i];
      body.style.setProperty(i ? '--sxr' : '--sxl', String(sc.scrollLeft));   // the scroller clamps it to what fits now
    });
  }

  /** The divider between the halves: drag it to give one side more room, double-click to center it. */
  function splitHandle() {
    const h = U.el('div', { class: 'rv-sp', title: 'Drag to resize the halves; double-click to center' });
    let box = null;
    drag(h, 'drag-split', () => { box = h.parentElement.getBoundingClientRect(); }, x => {
      if (box && box.width) { layout.split = D.layoutValue('split', (x - box.left) / box.width * 100); applyLayout(); }
    }, () => saveSetting('diffSplit', layout.split));
    h.addEventListener('dblclick', () => { layout.split = D.LAYOUT.split[2]; applyLayout(); saveSetting('diffSplit', layout.split); });
    return h;
  }

  // A sideways swipe (or shift+wheel) over a split file scrolls the half under the pointer. Passive: vertical scrolling
  // stays on the fast path, and nothing else in split view scrolls sideways, so there is no default to stop.
  pane().addEventListener('wheel', e => {
    if (!e.deltaX || !e.target.closest || e.target.closest('.rv-hs')) return;   // the scrollbars scroll themselves
    const body = e.target.closest('.rv-fb.sp'); if (!body) return;
    const r = body.getBoundingClientRect(), left = e.clientX - r.left < r.width * layout.split / 100;
    const sc = body.querySelector(left ? '.hs-l' : '.hs-r');
    if (sc) sc.scrollLeft += e.deltaMode === 1 ? e.deltaX * WHEEL_LINE_PX : e.deltaX;
  }, { passive: true });

  // ───────── layout: the file tree's width and visibility, the split divider; dragged here, saved as settings ─────────
  const layout = { split: D.LAYOUT.split[2], tree: D.LAYOUT.tree[2], treeOn: true, dragging: false };
  const treeTitle = () => (layout.treeOn ? 'Hide' : 'Show') + ' the file tree (t)';
  const saveSetting = (k, v) => U.post({ t: 'setting', k, v: String(v) });

  function applyLayout() {
    const rv = $('rv');
    rv.style.setProperty('--split', String(layout.split));
    rv.style.setProperty('--tree-w', layout.tree + 'px');
    rv.classList.toggle('notree', !layout.treeOn);
    const tg = pane().querySelector('.rv-tg'); if (tg) tg.title = treeTitle();
  }

  function toggleTree() {
    layout.treeOn = !layout.treeOn; applyLayout();
    saveSetting('reviewTree', layout.treeOn ? 'on' : 'off');
  }

  /**
   * Drag handle h: start() when the pointer goes down, move(x) at most once a frame while it moves, done() when it is let
   * go. The listeners are on the window, so a redraw that replaces the handle mid-drag doesn't strand it.
   */
  function drag(h, cls, start, move, done) {
    h.addEventListener('pointerdown', e => {
      if (e.button !== 0) return;
      e.preventDefault();
      try { h.setPointerCapture(e.pointerId); } catch (err) { /* capture only keeps the drag going outside the window */ }
      const rv = $('rv'); rv.classList.add('drag', cls); layout.dragging = true;
      start();
      let x = e.clientX, queued = false;
      const onMove = ev => { x = ev.clientX; if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; move(x); }); };
      const onUp = () => {
        removeEventListener('pointermove', onMove); removeEventListener('pointerup', onUp); removeEventListener('pointercancel', onUp);
        rv.classList.remove('drag', cls); layout.dragging = false;
        move(x); done();
      };
      addEventListener('pointermove', onMove); addEventListener('pointerup', onUp); addEventListener('pointercancel', onUp);
    });
  }

  {
    const z = $('rvz');
    let box = null;
    drag(z, 'drag-tree', () => { box = $('rv').getBoundingClientRect(); }, x => {
      if (!box) return;
      layout.tree = Math.min(D.layoutValue('tree', x - box.left), Math.max(D.LAYOUT.tree[0], Math.round(box.width * TREE_MAX_SHARE)));
      applyLayout();
    }, () => saveSetting('reviewTreeWidth', layout.tree));
    z.addEventListener('dblclick', () => { layout.tree = D.LAYOUT.tree[2]; applyLayout(); saveSetting('reviewTreeWidth', layout.tree); });
  }

  // ───────── comments and their threads ─────────
  const lastRow = tr => { let a = tr; while (a.nextElementSibling && a.nextElementSibling.classList.contains('cm')) a = a.nextElementSibling; return a; };
  const cols = tr => +(tr.closest('table').dataset.cols || 3);
  const editing = () => !!pane().querySelector('tr.cm.edit, .cmc .rbox');

  /**
   * Put every comment under its line, in whichever view it was left in. A comment of this view whose line has changed
   * since goes in a block at the top; one from another view whose line is not here waits for that view.
   */
  function placeNotes(p) {
    const box = pane();
    box.querySelectorAll('tr.cm:not(.edit), .rv-out').forEach(e => e.remove());
    const rows = [...box.querySelectorAll('tr.dl')].filter(tr => tr._ls);
    const unplaced = [];
    for (const n of p.notes) {
      const tr = rows.find(r => r._ls.some(l => D.noteMatches(n, l)));
      if (!tr) { if (D.noteScope(n) === p.scope) unplaced.push(n); continue; }
      const row = U.el('tr', { class: 'cm', 'data-id': n.id }, U.el('td', { colspan: cols(tr) }, card(p, n, tr)));
      lastRow(tr).after(row);
    }
    const bar = box.querySelector('.rv-bar');
    if (unplaced.length && bar) {
      bar.after(U.el('div', { class: 'rv-out' },
        U.el('div', { class: 'rv-out-h' }, plural(unplaced.length, 'comment') + ' on lines that have changed since'),
        ...unplaced.map(n => card(p, n, null))));
    }
    p.dirtyNotes = false;
  }

  /** Comments or a new diff arrived while an editor was open: apply them once it closes. */
  function flush(p) {
    if (editing()) return;
    if (p.pending) renderPane(p, true);
    else if (p.dirtyNotes) placeNotes(p);
  }

  /** One comment card. tr: the diff row it sits under (null when its line has changed since: then it quotes the code). */
  function card(p, n, tr) {
    const c = U.el('div', { class: 'cmc' + (n.resolved ? ' res' : ''), 'data-id': n.id });
    const redraw = () => c.replaceWith(card(p, n, tr));
    if (!tr) c.append(U.el('div', { class: 'cmc-loc' }, n.file + ':' + lineLabel(n) + (n.side === 'old' ? ' (removed line)' : '')),
      n.code ? U.el('pre', { class: 'cmc-code' }, n.code) : '');
    if (n.resolved && !p.open.has(n.id)) {
      const sum = U.el('div', { class: 'cmc-sum', title: 'Show the thread' }, U.el('span', { class: 'cmc-rs' }, '✓ Resolved'), firstLine(n.text),
        thread(n).length ? U.el('span', { class: 'cmc-w' }, replies(thread(n).length)) : '');
      sum.addEventListener('click', () => { p.open.add(n.id); redraw(); });
      c.append(sum);
      return c;
    }
    c.append(U.el('div', { class: 'cmt-t' }, n.text));
    for (const r of thread(n)) {
      c.append(U.el('div', { class: 'rp' + (r.by === CLAUDE ? ' cl' : '') },
        U.el('div', { class: 'rp-w' }, (r.by === CLAUDE ? 'Claude' : 'You') + ' · ' + U.ago(r.ts)),
        U.el('div', { class: 'rp-t' }, r.text)));
    }
    const range = lineLabel(n) !== String(n.line) ? ' · lines ' + lineLabel(n) : '';
    const act = (label, title, fn, cls = '') => { const b = U.el('button', { class: 'cx ' + cls, title }, label); b.addEventListener('click', fn); return b; };
    const reply = act('Reply', 'Answer in this thread', () => replyBox(p, n, c, redraw));
    const resolve = act(n.resolved ? 'Reopen' : 'Resolve', n.resolved ? 'Open this comment again' : 'Mark as done', () => {
      n.resolved = !n.resolved; if (n.resolved) p.open.delete(n.id);
      save(p, p.submitted); redraw();
    });
    const edit = tr ? act('Edit', 'Edit', () => openEditor(p, { tr }, n, c.closest('tr.cm'))) : '';
    const del = act('Delete', 'Delete', () => {
      p.notes = p.notes.filter(x => x !== n); p.deleted.add(n.id);
      const row = c.closest('tr.cm'); (row || c).remove();
      save(p);
    }, 'danger');
    c.append(U.el('div', { class: 'cmc-r' }, U.el('span', { class: 'cmc-w' }, 'You · ' + U.ago(n.ts) + range), reply, resolve, edit, del));
    return c;
  }

  function replyBox(p, n, c, redraw) {
    if (c.querySelector('.rbox')) return;
    const ta = U.el('textarea', { class: 'ask-ta', rows: 2, placeholder: 'Reply… (⌘↵ to send)' });
    const cancel = U.el('button', { class: 'cx' }, 'Cancel'), ok = U.el('button', { class: 'ask-send' }, 'Reply');
    const box = U.el('div', { class: 'rbox' }, ta, U.el('div', { class: 'ask-row' }, cancel, ok));
    const close = () => { box.remove(); flush(p); };
    const send = () => {
      const text = ta.value.trim(); if (!text) return;
      n.replies = [...thread(n), { id: rid(), by: YOU, text, ts: now() }];
      box.remove(); save(p); redraw(); flush(p);
    };
    ok.addEventListener('click', send); cancel.addEventListener('click', close);
    ta.addEventListener('keydown', e => { if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); send(); } else if (e.key === 'Escape') { e.stopPropagation(); close(); } });
    c.querySelector('.cmc-r').before(box);
    ta.focus();
  }

  /** The rows from cell a to cell b (same file), for a range comment. Null when they are in different files. */
  function rangeBetween(a, b) {
    const t = a.closest('table');
    if (!t || t !== b.closest('table')) return null;
    const all = [...t.querySelectorAll('tr.dl')];
    const i = all.indexOf(a.parentElement), j = all.indexOf(b.parentElement);
    if (i < 0 || j < 0) return null;
    const [s, e] = i <= j ? [a, b] : [b, a];
    const rows = all.slice(Math.min(i, j), Math.max(i, j) + 1).filter(r => r._ls);
    const codes = rows.map(r => (r._ls.find(l => l.side === e._l.side) || r._ls[0]).code);
    return { start: s._l, end: e._l, rows, code: D.rangeCode(codes) };
  }

  function closeEditor() {
    const prev = pane().querySelector('tr.cm.edit'); if (prev) prev.remove();
    pane().querySelectorAll('tr.cm[hidden]').forEach(r => { r.hidden = false; });
    pane().querySelectorAll('tr.sel').forEach(r => r.classList.remove('sel'));
  }

  /**
   * The comment editor under a row. at: { tr, info } for a new single-line comment, { tr, range } for a range, { tr } when
   * editing `existing` (then `replace` is its row, hidden while editing).
   */
  function openEditor(p, at, existing, replace) {
    closeEditor();
    if (replace) replace.hidden = true;
    const rows = at.range ? at.range.rows : [at.tr], anchorRow = rows[rows.length - 1];
    rows.forEach(r => r.classList.add('sel'));
    const ta = U.el('textarea', { class: 'ask-ta', rows: 3, placeholder: 'Comment for Claude… (⌘↵ to save)' });
    ta.value = existing ? existing.text : '';
    const span = at.range && at.range.rows.length > 1 ? U.el('span', { class: 'ask-note' }, 'lines ' + lineLabel({ line: at.range.end.line, side: at.range.end.side, startLine: at.range.start.line, startSide: at.range.start.side })) : '';
    const row = U.el('tr', { class: 'cm edit' }, U.el('td', { colspan: cols(anchorRow) }));
    const cancel = U.el('button', { class: 'cx' }, 'Cancel'), ok = U.el('button', { class: 'ask-send' }, existing ? 'Update' : 'Comment');
    const close = () => { closeEditor(); flush(p); };
    const commit = () => {
      const text = ta.value.trim(); if (!text) return;
      if (existing) existing.text = text;
      else {
        const end = at.range ? at.range.end : at.info;
        const n = { id: rid(), sha: p.scope, file: end.file, line: end.line, side: end.side, code: at.range ? at.range.code : D.rangeCode([end.code]), text, ts: now() };
        if (at.range && (at.range.start.line !== end.line || at.range.start.side !== end.side)) { n.startLine = at.range.start.line; n.startSide = at.range.start.side; }
        p.notes.push(n);
      }
      closeEditor(); save(p);
      if (p.pending) flush(p); else placeNotes(p);
    };
    ok.addEventListener('click', commit); cancel.addEventListener('click', close);
    ta.addEventListener('keydown', e => { if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); commit(); } else if (e.key === 'Escape') { e.stopPropagation(); close(); } });
    row.firstChild.append(U.el('div', { class: 'cmc edit' }, ta, U.el('div', { class: 'ask-row' }, span, cancel, ok)));
    (replace || lastRow(anchorRow)).after(row);
    ta.focus();
  }

  // Click a line number to comment, shift-click a second one for a range, alt-click to open the file in the editor.
  document.addEventListener('mousedown', e => { if (e.shiftKey && e.target.closest && e.target.closest('#rvd td.ln')) e.preventDefault(); });
  document.addEventListener('click', e => {
    const td = e.target.closest && e.target.closest('#rvd td.ln'); if (!td || !td._l) return;
    const p = cur(); if (!p || p.kind !== 'review') return;
    if (e.altKey) { openFile(p, td._l.file, td._l.side === 'new' ? td._l.line : null); return; }
    const range = e.shiftKey && p.anchor && p.anchor.isConnected ? rangeBetween(p.anchor, td) : null;
    p.anchor = td;
    openEditor(p, range ? { tr: td.parentElement, range } : { tr: td.parentElement, info: td._l }, null, null);
  });

  // Select code to comment on every line the selection touches: a Comment button appears where the mouse let go.
  const selBtn = U.el('button', { id: 'rvcbtn', hidden: true, title: 'Comment on the selected lines' }, '💬 Comment');
  document.body.append(selBtn);
  let selected = null, selAt = null;   // selAt: where the button was put, and the pane's scroll then

  /** Put the Comment button at (x, y), kept inside the window. */
  function placeSelBtn(x, y) {
    const w = selBtn.offsetWidth, h = selBtn.offsetHeight;
    selBtn.style.left = Math.max(8, Math.min(x, innerWidth - w - 8)) + 'px';
    selBtn.style.top = Math.max(8, Math.min(y, innerHeight - h - 8)) + 'px';
  }
  /** The pane scrolled: move the Comment button with the selection (selecting can scroll it), hide it once it's off. */
  function followSelection() {
    if (selBtn.hidden || !selAt) return;
    const s = getSelection();
    if (!selected || !s.rangeCount || s.isCollapsed) { selBtn.hidden = true; return; }
    const y = selAt.y - (pane().scrollTop - selAt.top), r = pane().getBoundingClientRect();
    if (y < paneTop() || y > r.bottom) { selBtn.hidden = true; return; }
    selBtn.style.top = y + 'px';
  }

  /** The line-number cell for a selection point: the side it is on in split view. Null outside a diff line. */
  function lnAt(node, offset) {
    const el = node.nodeType === 1 ? (node.childNodes[offset] || node) : node.parentElement;
    const tr = el && el.closest && el.closest('#rvd tr.dl'); if (!tr || !tr._ls) return null;
    const td = el.closest('td');
    if (td && td.classList.contains('ln') && td._l) return td;
    const own = td && td.previousElementSibling;
    if (own && own.classList.contains('ln') && own._l) return own;
    return [...tr.querySelectorAll('td.ln')].find(c => c._l) || null;
  }
  /** The code text of ln's line before (dir -1) or after (dir 1) a selection point: empty when the point is at that end. */
  function textBeside(ln, node, offset, dir) {
    const cd = ln.nextElementSibling && ln.nextElementSibling.classList.contains('cd') ? ln.nextElementSibling : ln.parentElement.querySelector('td.cd');
    const tx = cd && cd.querySelector('.tx'); if (!tx) return '';
    const r = document.createRange(); r.selectNodeContents(tx);
    try { if (dir < 0) r.setEnd(node, offset); else r.setStart(node, offset); } catch (e) { return ''; }
    return r.toString();
  }
  /** The same column's number cell on the next (dir 1) or previous (dir -1) diff line of the table. */
  function stepLn(ln, dir) {
    for (let tr = ln.parentElement; (tr = dir > 0 ? tr.nextElementSibling : tr.previousElementSibling);) {
      if (!tr.classList.contains('dl') || !tr._ls) continue;
      const c = tr.children[ln.cellIndex];
      return c && c._l ? c : [...tr.querySelectorAll('td.ln')].find(x => x._l) || null;
    }
    return null;
  }
  /** The selected diff lines, as a range for the comment editor, or null when the selection is not in one file's diff. */
  function codeSelection() {
    const p = cur(); if (!p || p.kind !== 'review') return null;
    const sel = getSelection(); if (!sel.rangeCount || sel.isCollapsed || !sel.toString().trim()) return null;
    const r = sel.getRangeAt(0);
    if (!pane().contains(r.commonAncestorContainer)) return null;
    let a = lnAt(r.startContainer, r.startOffset), b = lnAt(r.endContainer, r.endOffset);
    if (!a || !b) return null;
    // a drag from the end of one line, or to the start of the next, takes no text from that line: leave it out
    if (a.parentElement !== b.parentElement && !textBeside(a, r.startContainer, r.startOffset, 1).trim()) a = stepLn(a, 1) || a;
    if (a.parentElement !== b.parentElement && !textBeside(b, r.endContainer, r.endOffset, -1).trim()) b = stepLn(b, -1) || b;
    const range = rangeBetween(a, b);
    return range && range.rows.length ? { p, range } : null;
  }

  document.addEventListener('mouseup', e => {
    if (e.target === selBtn) return;
    setTimeout(() => {
      selected = codeSelection();
      if (!selected) { selBtn.hidden = true; return; }
      selBtn.hidden = false;
      placeSelBtn(e.clientX + 8, e.clientY + 12);
      selAt = { y: parseFloat(selBtn.style.top), top: pane().scrollTop };
    }, 0);
  });
  selBtn.addEventListener('mousedown', e => e.preventDefault());   // keep the selection until the click
  selBtn.addEventListener('click', () => {
    const s = selected; selected = null; selBtn.hidden = true;
    if (!s || !s.range.end.file || !s.range.rows.every(r => r.isConnected)) return;
    getSelection().removeAllRanges();
    const last = s.range.rows[s.range.rows.length - 1];
    openEditor(s.p, { tr: last, range: s.range }, null, null);
  });

  // n / p jump between files, v ticks the current file as viewed, t hides or shows the file tree.
  document.addEventListener('keydown', e => {
    const p = cur(); if (!p || p.kind !== 'review' || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === 'Escape') { selBtn.hidden = true; return; }
    if (/^(TEXTAREA|INPUT)$/.test(document.activeElement.tagName)) return;
    if (e.key === 'n' || e.key === 'p') stepFile(e.key === 'n' ? 1 : -1);
    else if (e.key === 't') toggleTree();
    else if (e.key === 'v') {
      const d = data(p), f = d && d.files && (d.files.find(x => x.path === p.curPath) || d.files[0]);
      if (f) setViewed(p, f, !p.filesSeen.has(keyOf(f)));
    }
  });

  /** Where file headers stop: just under the sticky toolbar. */
  const paneTop = () => { const b = pane().querySelector('.rv-bar'); return pane().getBoundingClientRect().top + (b ? b.offsetHeight : 0); };

  /** Scroll to the next (dir 1) or previous (dir -1) file. */
  function stepFile(dir) {
    const files = [...pane().querySelectorAll('.rv-f')], top = paneTop();
    const y = f => f.getBoundingClientRect().top - top;
    const f = dir > 0 ? files.find(x => y(x) > FILE_STEP_SLOP) : files.reverse().find(x => y(x) < -FILE_STEP_SLOP);
    if (f) f.scrollIntoView({ block: 'start' });
  }

  function scrollToFile(p, path) {
    const el = sectionOf(path); if (!el) return;
    p.curPath = path; p.spyHold = Date.now() + JUMP_SETTLE_MS;
    el.scrollIntoView({ block: 'start' });
    markCurrent(p);
  }

  /** Scroll-spy: the file at the top of the diff is the current one, highlighted in the tree. */
  function spy(p) {
    const box = pane(), files = [...box.querySelectorAll('.rv-f')]; if (!files.length || Date.now() < (p.spyHold || 0)) return;
    // at the bottom the last files can't reach the top: keep a clicked one current while it is on screen
    const kept = p.curPath && sectionOf(p.curPath);
    if (kept && box.scrollTop + box.clientHeight >= box.scrollHeight - 2 && kept.getBoundingClientRect().top < box.getBoundingClientRect().bottom) return;
    const top = paneTop() + FILE_STEP_SLOP;
    let at = files[0];
    for (const f of files) { if (f.getBoundingClientRect().top <= top) at = f; else break; }
    if (p.curPath === at.dataset.path) return;
    p.curPath = at.dataset.path;
    markCurrent(p);
  }

  function markCurrent(p) {
    list().querySelectorAll('.tr-f.on').forEach(r => r.classList.remove('on'));
    const row = [...list().querySelectorAll('.tr-f')].find(r => r.dataset.path === p.curPath);
    if (row) { row.classList.add('on'); row.scrollIntoView({ block: 'nearest' }); }
  }

  let spying = false;
  document.addEventListener('scroll', e => {
    if (e.target !== pane()) return;
    followSelection();
    if (spying) return;
    spying = true;
    requestAnimationFrame(() => { spying = false; const p = cur(); if (p && p.kind === 'review') spy(p); });
  }, true);

  /** Scroll to the file named q (its path, its file name, or part of its path). Returns the path, or null. */
  function jumpFile(p, q) {
    const want = String(q).toLowerCase(), d = data(p), paths = d && d.files ? d.files.map(f => f.path) : [];
    const path = paths.find(x => x.toLowerCase() === want) || paths.find(x => U.basename(x).toLowerCase() === want) ||
      paths.find(x => x.toLowerCase().includes(want));
    if (!path) return null;
    let unfolded = false;
    for (const dir of [...p.treeFold]) if (path.startsWith(dir + '/')) { p.treeFold.delete(dir); unfolded = true; }
    if (unfolded) renderList(p);
    const el = sectionOf(path); if (!el) return path;
    el.classList.remove('collapsed'); p.fold.set(path, false); restoreSides(p, el);
    el.scrollIntoView({ block: 'start', behavior: 'smooth' });
    glow(el);
    p.curPath = path; p.spyHold = Date.now() + JUMP_SETTLE_MS; markCurrent(p);
    return path;
  }

  // ───────── native → web ─────────
  /**
   * r: the repo's state and the saved comments. Sent on open (with `scope`, and `file` when asked) and again, without
   * them, whenever HEAD, the working tree or the remotes move: then the open view keeps its place and reloads in place.
   */
  function update(r) {
    let p = S.plans.get(r.path);
    const isNew = !p;
    if (isNew) {
      p = { kind: 'review', path: r.path, cache: new Map(), asked: new Set(), fold: new Map(), treeFold: new Set(), open: new Set(), deleted: new Set(),
        comments: [], notes: r.notes || [], filesSeen: new Set(r.filesSeen || []), submitted: !!r.submitted, scope: 'all', side: 'files',
        sig: r.sig, curPath: null, scroll: 0, hx: new Map() };
      S.plans.set(r.path, p); S.order.push(r.path);
    }
    Object.assign(p, { name: r.name, repo: r.repo, branch: r.branch, base: r.base, baseNote: r.baseNote, pushed: r.pushed || '',
      ahead: r.ahead || 0, unpushed: r.unpushed || 0, wip: r.wip || 0, missing: false });
    if (p.sig !== r.sig) {   // the repo moved: every view is stale. Keep the shown one on screen until its new diff arrives.
      p.sig = r.sig; p.asked.clear();
      for (const k of [...p.cache.keys()]) if (k !== p.scope) p.cache.delete(k);
    }
    const scopeChanged = D.SCOPES.includes(r.scope) && r.scope !== p.scope;
    if (scopeChanged) { p.scope = r.scope; p.curPath = null; }
    if (r.file) p.jump = r.file;

    if (!S.active) activate(p.path);   // shows it (app.js render → mount)
    else if (S.active === p.path && pane().dataset.path === p.path) {
      if (scopeChanged) show(p);
      else {
        renderList(p); request(p);
        if (p.jump && data(p)) { jumpFile(p, p.jump); p.jump = null; }
      }
    } else if (pane().dataset.path === p.path) delete pane().dataset.path;   // draw it afresh when its tab is shown again
    tabs(); C.bar();
  }

  /** The diff for scope k. Dropped when it was asked for under the other whitespace setting or an older repo state. */
  function diff(path, k, d) {
    const p = S.plans.get(path); if (!p || p.kind !== 'review') return;
    if ((d.ws || 'show') !== prefs.diffWhitespace || (d.sig && d.sig !== p.sig)) return;
    const files = d.error ? [] : D.parsePatch(d.patch);
    const untracked = new Set(d.untracked || []);
    for (const f of files) if (untracked.has(f.path)) f.status = 'untracked';
    const refresh = p.cache.has(k);
    p.cache.set(k, { files, truncated: !!d.truncated, error: d.error || '' });
    if (k !== p.scope || S.active !== path || pane().dataset.path !== path) return;
    renderList(p);
    if (editing()) { p.pending = true; return; }   // don't throw away a comment being typed: redraw when it closes
    renderPane(p, refresh);
  }

  /**
   * Comments changed natively (Claude replied or resolved). Native's copy has every reply; the local copy has edits it may
   * not have processed yet. So: native's notes and resolved flags, local text, replies unioned by id, local-only notes kept,
   * locally deleted ones left out.
   */
  function notes(path, d) {
    const p = S.plans.get(path); if (!p || p.kind !== 'review') return;
    const local = new Map(p.notes.map(n => [n.id, n]));
    const incoming = (d.notes || []).filter(n => !p.deleted.has(n.id)), ids = new Set(incoming.map(n => n.id));
    p.notes = [...incoming.map(n => {
      const l = local.get(n.id); if (!l) return n;
      const known = new Set(thread(n).map(r => r.id));
      return { ...n, text: l.text, replies: [...thread(n), ...thread(l).filter(r => !known.has(r.id))].sort((a, b) => a.ts - b.ts) };
    }), ...p.notes.filter(n => !ids.has(n.id))];
    p.submitted = !!d.submitted && p.notes.length > 0;
    if (S.active !== path) return;
    renderList(p);
    if (pane().dataset.path === path && data(p)) { p.dirtyNotes = true; flush(p); }
  }

  function setPrefs(v) {
    // the layout keys come only from native (the drawer sends the rest); a drag in progress wins over an older echo
    if (!layout.dragging && ('diffSplit' in v || 'reviewTree' in v || 'reviewTreeWidth' in v)) {
      if ('diffSplit' in v) layout.split = D.layoutValue('split', v.diffSplit);
      if ('reviewTreeWidth' in v) layout.tree = D.layoutValue('tree', v.reviewTreeWidth);
      if ('reviewTree' in v) layout.treeOn = v.reviewTree !== 'off';
      applyLayout();
    }
    const view = v.diffView === 'split' ? 'split' : 'unified', ws = v.diffWhitespace === 'hide' ? 'hide' : 'show';
    const wsChanged = ws !== prefs.diffWhitespace, viewChanged = view !== prefs.diffView;
    prefs.diffView = view; prefs.diffWhitespace = ws;
    if (wsChanged) for (const p of S.plans.values()) if (p.kind === 'review') { p.cache.clear(); p.asked.clear(); }
    const p = cur();
    if (!p || p.kind !== 'review' || !(wsChanged || viewChanged) || pane().dataset.path !== p.path) return;
    if (wsChanged) show(p); else renderPane(p, true);
  }

  function mount(p) {
    if (pane().dataset.path === p.path) return;
    show(p);
  }

  /** Claude points the user at a file in the diff: its path, its file name, or part of its path. */
  function goto(p, target) {
    const t = String(target).trim();
    if (!t) return 'no target';
    if (!data(p)) { p.jump = t; return 'ok file ' + t + ' (once the diff has loaded)'; }
    const f = jumpFile(p, t);
    return f ? 'ok file ' + f : 'not found in ' + p.name + ' (' + SCOPE_LABEL[p.scope] + '): ' + target;
  }

  return { update, diff, notes, setPrefs, mount, goto };
})();
