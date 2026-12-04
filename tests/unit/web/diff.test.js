// Unit tests for Resources/web/diff.js (the review pane's pure helpers). Run: scripts/unit.sh
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const D = require(path.join(__dirname, '../../../Resources/web/diff.js'));

const PATCH = [
  'diff --git a/src/a.ts b/src/a.ts',
  'index 1111111..2222222 100644',
  '--- a/src/a.ts',
  '+++ b/src/a.ts',
  '@@ -1,4 +1,4 @@ function top()',
  ' const a = 1;',
  '-const b = 2;',
  '-const c = 3;',
  '+const b = 20;',
  ' const d = 4;',
  '\\ No newline at end of file',
  'diff --git a/new.txt b/new.txt',
  'new file mode 100644',
  '--- /dev/null',
  '+++ b/new.txt',
  '@@ -0,0 +1 @@',
  '+hello',
  'diff --git a/old.md b/renamed.md',
  'similarity index 100%',
  'rename from old.md',
  'rename to renamed.md',
  'diff --git a/img.png b/img.png',
  'Binary files a/img.png and b/img.png differ',
  'diff --git a/gone.js b/gone.js',
  'deleted file mode 100644',
  '--- a/gone.js',
  '+++ /dev/null',
  '@@ -1 +0,0 @@',
  '-bye',
].join('\n');

test('parsePatch: files, statuses, counts and line numbers', () => {
  const files = D.parsePatch(PATCH);
  assert.deepEqual(files.map(f => [f.path, f.status, f.add, f.del, f.binary]), [
    ['src/a.ts', 'modified', 1, 2, false],
    ['new.txt', 'added', 1, 0, false],
    ['renamed.md', 'renamed', 0, 0, false],
    ['img.png', 'modified', 0, 0, true],
    ['gone.js', 'deleted', 0, 1, false],
  ]);
  assert.equal(files[2].old, 'old.md');
  const h = files[0].hunks[0];
  assert.equal(h.ctx, 'function top()');
  assert.deepEqual(h.lines.map(l => [l.t, l.o, l.n]), [
    [' ', 1, 1], ['-', 2, undefined], ['-', 3, undefined], ['+', undefined, 2], [' ', 4, 3], ['\\', undefined, undefined],
  ]);
  assert.deepEqual([h.o0, h.oc, h.n0, h.nc], [1, 4, 1, 4]);
  const one = files[1].hunks[0];                              // "@@ -0,0 +1 @@": a missing count means 1
  assert.deepEqual([one.o0, one.oc, one.n0, one.nc], [0, 0, 1, 1]);
});

test('parsePatch: empty and junk input give no files', () => {
  assert.deepEqual(D.parsePatch(''), []);
  assert.deepEqual(D.parsePatch('not a diff\n+++ nothing'), []);
});

test('splitRows: pairs removals with the additions after them, pads the shorter side', () => {
  const lines = D.parsePatch(PATCH)[0].hunks[0].lines;
  const rows = D.splitRows(lines);
  assert.equal(rows.length, 5);
  assert.equal(rows[0].l, rows[0].r);                       // context sits on both sides
  assert.deepEqual([rows[1].l.s, rows[1].r.s], ['const b = 2;', 'const b = 20;']);
  assert.deepEqual([rows[2].l.s, rows[2].r], ['const c = 3;', null]);
  assert.ok(rows[4].note);
});

test('splitRows: additions with no removals go on the right only', () => {
  const rows = D.splitRows([{ t: '+', n: 1, s: 'x' }, { t: '+', n: 2, s: 'y' }]);
  assert.deepEqual(rows.map(r => [r.l, r.r.s]), [[null, 'x'], [null, 'y']]);
});

test('hash: stable 8 hex chars', () => {
  assert.equal(D.hash(''), '811c9dc5');
  assert.match(D.hash('abc'), /^[0-9a-f]{8}$/);
  assert.equal(D.hash('abc'), D.hash('abc'));
  assert.notEqual(D.hash('abc'), D.hash('abd'));
});

test('fileKey: the path plus its diff, so it changes when the file diff changes and not otherwise', () => {
  const [a] = D.parsePatch(PATCH), [b] = D.parsePatch(PATCH);
  assert.equal(D.fileKey(a), D.fileKey(b));
  assert.ok(D.fileKey(a).startsWith('src/a.ts:'));
  b.hunks[0].lines[3].s = 'const b = 21;';
  assert.notEqual(D.fileKey(a), D.fileKey(b));
});

test('hiddenBefore: unchanged lines above each hunk', () => {
  const hunks = [{ o0: 10, oc: 5 }, { o0: 15, oc: 3 }, { o0: 40, oc: 2 }];
  assert.equal(D.hiddenBefore(hunks, 0), 9);                   // lines 1-9
  assert.equal(D.hiddenBefore(hunks, 1), 0);                   // right after the first hunk
  assert.equal(D.hiddenBefore(hunks, 2), 22);                  // lines 18-39
  assert.equal(D.hiddenBefore([{ o0: 0, oc: 0 }], 0), 0);      // a new file
  assert.equal(D.hiddenBefore(hunks, 9), 0);
});

test('fileTree: folders first, sorted, single-folder chains merged, the top level never merged', () => {
  const t = D.fileTree(['src/app/b.ts', 'README.md', 'src/app/a.ts', 'src/lib/x/y/z.ts', 'docs/one.md', 'a.md']);
  assert.deepEqual(t.files.map(f => f.name), ['a.md', 'README.md']);
  assert.deepEqual(t.dirs.map(d => d.name), ['docs', 'src']);
  const src = t.dirs[1];
  assert.deepEqual(src.dirs.map(d => [d.name, d.path]), [['app', 'src/app'], ['lib/x/y', 'src/lib/x/y']]);
  assert.deepEqual(src.dirs[0].files.map(f => [f.name, f.i]), [['a.ts', 2], ['b.ts', 0]]);
  assert.deepEqual(D.fileTree(['only/one/deep.txt']).dirs.map(d => d.name), ['only/one']);
  assert.deepEqual(D.fileTree([]), { name: '', path: '', dirs: [], files: [] });
});

test('treeOrder: the files in the order the tree lists them, folders before files at every level', () => {
  const paths = ['api/preload.ts', 'api/tests/prompts/base.test.ts', 'api/tests/prompts/write/x.test.ts', 'api/utils/m.ts', 'README.md'];
  assert.deepEqual(D.treeOrder(paths).map(i => paths[i]),
    ['api/tests/prompts/write/x.test.ts', 'api/tests/prompts/base.test.ts', 'api/utils/m.ts', 'api/preload.ts', 'README.md']);
  assert.deepEqual(D.treeOrder([]), []);
});

test('wordDiff: the changed tokens of a changed line, as character ranges', () => {
  assert.deepEqual(D.wordDiff('const b = 2;', 'const b = 20;'), { a: [[10, 11]], b: [[10, 12]] });
  assert.deepEqual(D.wordDiff('foo(a, b)', 'foo(a, c, b)'), { a: [], b: [[7, 10]] });
  assert.deepEqual(D.wordDiff('let x = old(1)', 'let y = new(1)'), { a: [[4, 5], [8, 11]], b: [[4, 5], [8, 11]] });
  assert.equal(D.wordDiff('alpha', 'beta'), null);              // nothing in common: the line tint says enough
  assert.equal(D.wordDiff('a b', 'c d'), null);                 // only spaces in common
  assert.equal(D.wordDiff('x'.repeat(10) + ' ' + 'y '.repeat(600), 'z '.repeat(600)), null);   // too big to compare
});

test('markWords: pairs each removal with the addition after it', () => {
  const lines = [{ t: ' ', s: 'a' }, { t: '-', s: 'x = 1' }, { t: '-', s: 'gone' }, { t: '+', s: 'x = 2' }, { t: ' ', s: 'b' }];
  D.markWords(lines);
  assert.deepEqual(lines[1].w, [[4, 5]]);
  assert.deepEqual(lines[3].w, [[4, 5]]);
  assert.equal(lines[2].w, undefined);
  assert.equal(lines[0].w, undefined);
});

test('rangeCode: caps each line and long ranges', () => {
  assert.equal(D.rangeCode(['a', 'b']), 'a\nb');
  assert.equal(D.rangeCode(['x'.repeat(500)]).length, D.MAX_CODE_CHARS);
  const many = Array.from({ length: 80 }, (_, i) => 'l' + i);
  const out = D.rangeCode(many).split('\n');
  assert.equal(out.length, D.MAX_CODE_LINES + 1);
  assert.equal(out[D.MAX_CODE_LINES - 1], '…');
  assert.equal(out[out.length - 1], 'l79');
});

test('noteMatches: file, line, side and the last code line must agree, in any view', () => {
  const n = { sha: 'all', file: 'a.ts', line: 3, side: 'new', code: 'first\nconst x = 1;' };
  const l = { file: 'a.ts', line: 3, side: 'new', code: 'const x = 1;' };
  assert.ok(D.noteMatches(n, l));
  assert.ok(D.noteMatches({ ...n, sha: 'committed' }, l));
  assert.ok(!D.noteMatches(n, { ...l, file: 'b.ts' }));
  assert.ok(!D.noteMatches(n, { ...l, side: 'old' }));
  assert.ok(!D.noteMatches(n, { ...l, line: 4 }));
  assert.ok(!D.noteMatches(n, { ...l, code: 'const x = 2;' }));      // the line changed: the comment is outdated
  assert.ok(D.noteMatches({ ...n, code: '' }, { ...l, code: 'anything' }));
  const long = 'y'.repeat(400);
  assert.ok(D.noteMatches({ ...n, code: D.rangeCode([long]) }, { ...l, code: long }));
});

test('noteScope: the view a comment was left in, older keys mapped', () => {
  for (const s of D.SCOPES) assert.equal(D.noteScope({ sha: s }), s);
  assert.equal(D.noteScope({ sha: 'WIP' }), 'all');
  assert.equal(D.noteScope({ sha: 'ALL' }), 'committed');
  assert.equal(D.noteScope({ sha: 'abc1234def' }), 'committed');
});

test('langFor: by extension, Makefile, unknown', () => {
  assert.equal(D.langFor('src/a.TS'), 'typescript');
  assert.equal(D.langFor('Makefile'), 'makefile');
  assert.equal(D.langFor('x.vue'), 'xml');
  assert.equal(D.langFor('README'), null);
  assert.equal(D.langFor('a.unknownext'), null);
});

test('lineWidth: characters, with tabs stopping every 4 columns (sizes split view)', () => {
  assert.equal(D.lineWidth(''), 0);
  assert.equal(D.lineWidth(undefined), 0);
  assert.equal(D.lineWidth('abc'), 3);
  assert.equal(D.lineWidth('\tx'), 5);
  assert.equal(D.lineWidth('ab\tx'), 5);
  assert.equal(D.lineWidth('abcd\tx'), 9);
  assert.equal(D.lineWidth('é😀'), 2);       // code points, not UTF-16 units
});

test('sideWidths: each side of a split view sized by its own longest line', () => {
  const f = { hunks: [{ lines: [
    { t: ' ', s: 'ctx' }, { t: '-', s: 'removed line' }, { t: '+', s: 'added, and much longer' },
    { t: '\\', s: '\\ No newline at end of file, a long note' },
  ] }] };
  assert.deepEqual(D.sideWidths(f), { old: 12, new: 22 });
  assert.deepEqual(D.sideWidths({ hunks: [{ lines: [{ t: '+', s: 'new file' }] }] }), { old: 0, new: 8 });
  assert.deepEqual(D.sideWidths({ hunks: [] }), { old: 0, new: 0 });
});

test('layoutValue: the dragged split and tree width, clamped to their ranges', () => {
  assert.equal(D.layoutValue('split', 50), 50);
  assert.equal(D.layoutValue('split', '37.46'), 37.5);
  assert.equal(D.layoutValue('split', 5), 20);
  assert.equal(D.layoutValue('split', 99), 80);
  assert.equal(D.layoutValue('split', ''), 50);
  assert.equal(D.layoutValue('split', undefined), 50);
  assert.equal(D.layoutValue('tree', '320'), 320);
  assert.equal(D.layoutValue('tree', 20), 160);
  assert.equal(D.layoutValue('tree', 'wide'), 260);
});
