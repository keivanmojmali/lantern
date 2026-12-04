// Pure helpers for the git review pane: parse a unified patch, build the file tree, pair lines for the split view, find
// the changed words in a changed line, key files, match comments to lines. No DOM and no globals beyond D, so
// tests/unit/web/diff.test.js runs this file under node.
const D = (() => {
  /** File extension → highlight.js language name. */
  const LANG = { js: 'javascript', mjs: 'javascript', cjs: 'javascript', jsx: 'javascript', ts: 'typescript', tsx: 'typescript', mts: 'typescript',
    vue: 'xml', html: 'xml', xml: 'xml', svg: 'xml', py: 'python', go: 'go', rb: 'ruby', rs: 'rust', java: 'java', kt: 'kotlin', swift: 'swift',
    c: 'c', h: 'c', cpp: 'cpp', cc: 'cpp', hpp: 'cpp', cs: 'csharp', php: 'php', sh: 'bash', zsh: 'bash', bash: 'bash', json: 'json', yml: 'yaml',
    yaml: 'yaml', toml: 'ini', ini: 'ini', css: 'css', scss: 'scss', less: 'less', sql: 'sql', md: 'markdown', graphql: 'graphql', gql: 'graphql',
    lua: 'lua', pl: 'perl', r: 'r' };
  /** Code kept on a comment, per line: enough to recognise the line, not the whole file. */
  const MAX_CODE_CHARS = 300;
  /** A range comment keeps at most this many lines of code (first lines, an ellipsis, the last line). */
  const MAX_CODE_LINES = 50;
  const ELLIPSIS = '…';
  /** Word diff gives up on a line pair whose token grid is bigger than this (it is quadratic); the line tint stays. */
  const MAX_WORD_GRID = 250000;
  /** The review's views, and the view a comment from an older version (a commit sha, ALL or WIP) belongs to. */
  const SCOPES = ['all', 'committed', 'pushed'];

  /** The highlight.js language for a file path, or null (the caller checks the language is loaded). */
  function langFor(path) {
    const name = String(path).split('/').pop().toLowerCase();
    if (name === 'makefile') return 'makefile';
    const ext = name.includes('.') ? name.split('.').pop() : name;
    return LANG[ext] || null;
  }

  /**
   * Unified diff text → files. Each file: { path, old, status, binary, add, del, hunks: [{ head, ctx, o0, oc, n0, nc, lines }] }
   * (o0/oc and n0/nc: the hunk's first line and line count on the old and new side).
   * A line is { t: '+' | '-' | ' ' | '\\', o?: old number, n?: new number, s: text }.
   */
  function parsePatch(text) {
    const files = []; let f = null, h = null, o = 0, n = 0;
    for (const line of String(text).split('\n')) {
      if (line.startsWith('diff --git ')) {
        const m = /^diff --git a\/(.+?) b\/(.+)$/.exec(line);
        f = { path: m ? m[2] : line.slice(11), old: m ? m[1] : '', status: 'modified', hunks: [], add: 0, del: 0, binary: false };
        files.push(f); h = null; continue;
      }
      if (!f) continue;
      if (line.startsWith('@@')) {
        const m = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$/.exec(line);
        if (!m) continue;
        o = +m[1]; n = +m[3];
        h = { head: line, ctx: m[5], o0: o, oc: m[2] == null ? 1 : +m[2], n0: n, nc: m[4] == null ? 1 : +m[4], lines: [] };
        f.hunks.push(h); continue;
      }
      if (h) {
        const c = line[0];
        if (c === '+') { h.lines.push({ t: '+', n: n++, s: line.slice(1) }); f.add++; }
        else if (c === '-') { h.lines.push({ t: '-', o: o++, s: line.slice(1) }); f.del++; }
        else if (c === ' ') h.lines.push({ t: ' ', o: o++, n: n++, s: line.slice(1) });
        else if (c === '\\') h.lines.push({ t: '\\', s: line });
        continue;
      }
      if (line.startsWith('new file mode')) f.status = 'added';
      else if (line.startsWith('deleted file mode')) f.status = 'deleted';
      else if (line.startsWith('rename from ')) { f.status = 'renamed'; f.old = line.slice(12); }
      else if (line.startsWith('rename to ')) f.path = line.slice(10);
      else if (line.startsWith('Binary files') || line.startsWith('GIT binary patch')) f.binary = true;
    }
    return files;
  }

  /**
   * One hunk's lines → split-view rows { l, r }: context on both sides, a run of removals paired with the run of
   * additions after it, the shorter side padded with null. A "\ No newline" marker becomes { note }.
   */
  function splitRows(lines) {
    const rows = []; let i = 0;
    while (i < lines.length) {
      const x = lines[i];
      if (x.t === ' ') { rows.push({ l: x, r: x }); i++; continue; }
      if (x.t === '\\') { rows.push({ note: x }); i++; continue; }
      const dels = [], adds = [];
      while (i < lines.length && lines[i].t === '-') dels.push(lines[i++]);
      while (i < lines.length && lines[i].t === '+') adds.push(lines[i++]);
      for (let k = 0; k < Math.max(dels.length, adds.length); k++) rows.push({ l: dels[k] || null, r: adds[k] || null });
    }
    return rows;
  }

  /** FNV-1a, 32-bit, as 8 hex chars. Short and stable: used to notice that a file's diff changed. */
  function hash(s) {
    let h = 0x811c9dc5;
    for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; }
    return h.toString(16).padStart(8, '0');
  }

  /** Key for a file's "Viewed" tick: the path and its diff, so a tick clears when the file changes again. */
  function fileKey(f) {
    const body = f.hunks.map(h => h.lines.map(l => l.t + l.s).join('\n')).join('\n');
    return f.path + ':' + hash(f.status + (f.binary ? 'bin' : '') + body);
  }

  /** Unchanged old-side lines hidden above hunk i (between it and the hunk before, or the top of the file). */
  function hiddenBefore(hunks, i) {
    const h = hunks[i]; if (!h) return 0;
    if (i === 0) return Math.max(0, h.o0 - 1);
    const p = hunks[i - 1];
    return Math.max(0, h.o0 - (p.o0 + p.oc));
  }

  /**
   * Changed paths → a folder tree like an editor's: { name, path, dirs: [node], files: [{ name, path, i }] }, folders first,
   * then files, each sorted by name. A folder holding only one folder is merged with it ("src/app"). i: the index in `paths`.
   */
  function fileTree(paths) {
    const root = { name: '', path: '', dirs: [], files: [] }, byPath = new Map([['', root]]);
    paths.forEach((p, i) => {
      const parts = String(p).split('/'); let node = root, at = '';
      for (const d of parts.slice(0, -1)) {
        at = at ? at + '/' + d : d;
        let next = byPath.get(at);
        if (!next) { next = { name: d, path: at, dirs: [], files: [] }; node.dirs.push(next); byPath.set(at, next); }
        node = next;
      }
      node.files.push({ name: parts[parts.length - 1], path: p, i });
    });
    const by = (a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' });
    const tidy = node => {
      node.dirs.forEach(tidy);
      node.dirs.sort(by); node.files.sort(by);
      if (node !== root) while (node.dirs.length === 1 && !node.files.length) {
        const c = node.dirs[0];
        node.name += '/' + c.name; node.path = c.path; node.dirs = c.dirs; node.files = c.files;
      }
    };
    tidy(root);
    return root;
  }

  /** The indexes of `paths` in the order the tree lists them with every folder open: the order the diff shows its files in. */
  function treeOrder(paths) {
    const out = [], walk = node => { node.dirs.forEach(walk); node.files.forEach(f => out.push(f.i)); };
    walk(fileTree(paths));
    return out;
  }

  /** Words, runs of spaces and single punctuation marks: what an editor's word diff compares. */
  const tokens = s => String(s).match(/[A-Za-z0-9_$]+|\s+|[^A-Za-z0-9_$\s]/g) || [];

  /**
   * The changed parts of a removed line a and the added line b that replaced it: { a: [[start, end]], b: [[start, end]] }
   * as character ranges. Null when the lines share nothing but spaces (the whole line changed) or are too long to compare.
   */
  function wordDiff(a, b) {
    const x = tokens(a), y = tokens(b);
    let pre = 0; while (pre < x.length && pre < y.length && x[pre] === y[pre]) pre++;
    let suf = 0; while (suf < x.length - pre && suf < y.length - pre && x[x.length - 1 - suf] === y[y.length - 1 - suf]) suf++;
    const xm = x.slice(pre, x.length - suf), ym = y.slice(pre, y.length - suf);
    if ((xm.length + 1) * (ym.length + 1) > MAX_WORD_GRID) return null;
    // LCS over the middle; keep[i] marks the tokens both lines share
    const W = ym.length + 1, L = new Uint32Array((xm.length + 1) * W);
    for (let i = xm.length - 1; i >= 0; i--) for (let j = ym.length - 1; j >= 0; j--)
      L[i * W + j] = xm[i] === ym[j] ? L[(i + 1) * W + j + 1] + 1 : Math.max(L[(i + 1) * W + j], L[i * W + j + 1]);
    const kx = new Array(xm.length).fill(false), ky = new Array(ym.length).fill(false);
    for (let i = 0, j = 0; i < xm.length && j < ym.length;) {
      if (xm[i] === ym[j]) { kx[i++] = true; ky[j++] = true; }
      else if (L[(i + 1) * W + j] >= L[i * W + j + 1]) i++; else j++;
    }
    const shared = [...x.slice(0, pre), ...xm.filter((_, i) => kx[i]), ...x.slice(x.length - suf)].some(t => /\S/.test(t));
    if (!shared) return null;
    const ranges = (all, keep) => {
      const out = []; let pos = all.slice(0, pre).join('').length;
      keep.forEach((k, i) => {
        const t = all[pre + i], end = pos + t.length;
        if (!k) { const last = out[out.length - 1]; if (last && last[1] === pos) last[1] = end; else out.push([pos, end]); }
        pos = end;
      });
      return out;
    };
    return { a: ranges(x, kx), b: ranges(y, ky) };
  }

  /** Pair each run of removed lines with the run of added lines after it (as the split view does) and set .w on both: the changed character ranges. */
  function markWords(lines) {
    for (let i = 0; i < lines.length;) {
      if (lines[i].t !== '-') { i++; continue; }
      const dels = [], adds = [];
      while (i < lines.length && lines[i].t === '-') dels.push(lines[i++]);
      while (i < lines.length && lines[i].t === '+') adds.push(lines[i++]);
      for (let k = 0; k < Math.min(dels.length, adds.length); k++) {
        const w = wordDiff(dels[k].s, adds[k].s);
        if (w) { dels[k].w = w.a; adds[k].w = w.b; }
      }
    }
    return lines;
  }

  /** The code saved on a comment: each line capped, a long range cut to its first lines and its last line. */
  function rangeCode(codes) {
    const capped = codes.map(c => String(c).slice(0, MAX_CODE_CHARS));
    if (capped.length <= MAX_CODE_LINES) return capped.join('\n');
    return [...capped.slice(0, MAX_CODE_LINES - 1), ELLIPSIS, capped[capped.length - 1]].join('\n');
  }

  /**
   * Does comment n sit on line l ({ file, line, side, code })? It sits on its last line, and only while that line still
   * reads the same: the views move as code changes, so a line number alone would drift. Any view: a comment left in All
   * code shows in Committed too when its line is there.
   */
  function noteMatches(n, l) {
    if (n.file !== l.file || n.line !== l.line || n.side !== l.side) return false;
    if (!n.code) return true;
    const last = String(n.code).split('\n').pop();
    return last === String(l.code).slice(0, MAX_CODE_CHARS);
  }

  /** Columns a diff line takes in the code font: tabs stop every TAB_SIZE (style.css's tab-size). Sizes split view. */
  const TAB_SIZE = 4;
  function lineWidth(s) {
    let w = 0;
    for (const ch of String(s || '')) w = ch === '\t' ? w + TAB_SIZE - (w % TAB_SIZE) : w + 1;
    return w;
  }

  /** The widest line on each side of a split view, in columns: old (context and removed lines), new (context and added). */
  function sideWidths(f) {
    let old = 0, neu = 0;
    for (const h of f.hunks) for (const l of h.lines) {
      if (l.t === '\\') continue;
      const w = lineWidth(l.s);
      if (l.t !== '+') old = Math.max(old, w);
      if (l.t !== '-') neu = Math.max(neu, w);
    }
    return { old, new: neu };
  }

  /**
   * The review layout the user drags, each as [min, max, default]: split is where the split view's divider sits, in
   * percent of the file's width (past 20/80 one half is too thin to read); tree is the file tree's width in CSS pixels.
   * The native settings refuse anything outside the same ranges (SettingsDB.webNumeric).
   */
  const LAYOUT = { split: [20, 80, 50], tree: [160, 600, 260] };
  /** A layout value from a setting or a drag, clamped to its range (rounded to 0.1); the default when it isn't a number. */
  function layoutValue(k, v) {
    const [min, max, def] = LAYOUT[k], n = typeof v === 'number' ? v : parseFloat(v);
    return Number.isFinite(n) ? Math.round(Math.min(max, Math.max(min, n)) * 10) / 10 : def;
  }

  /** The view a comment belongs to. Older versions keyed comments by a commit sha or ALL (committed), or WIP (all). */
  function noteScope(n) {
    if (SCOPES.includes(n.sha)) return n.sha;
    return n.sha === 'WIP' ? 'all' : 'committed';
  }

  return { LANG, MAX_CODE_CHARS, MAX_CODE_LINES, SCOPES, langFor, parsePatch, splitRows, hash, fileKey, hiddenBefore, fileTree, treeOrder,
    wordDiff, markWords, rangeCode, noteMatches, noteScope, lineWidth, sideWidths, LAYOUT, layoutValue };
})();
if (typeof module !== 'undefined') module.exports = D;
