// Unit tests for the DOM-free parts of Resources/web/util.js. Run: scripts/unit.sh
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const U = require(path.join(__dirname, '../../../Resources/web/util.js'));

test('esc: escapes the HTML specials', () => {
  assert.equal(U.esc(`<a href="x">&'</a>`), '&lt;a href=&quot;x&quot;&gt;&amp;&#39;&lt;/a&gt;');
});

test('basename / dirname', () => {
  assert.equal(U.basename('/a/b/c.md'), 'c.md');
  assert.equal(U.dirname('/a/b/c.md'), '/a/b');
  assert.equal(U.dirname('/c.md'), '/');
});

test('ago: just now, minutes, hours, days', () => {
  const now = Date.now() / 1000;
  assert.equal(U.ago(now - 5), 'just now');
  assert.equal(U.ago(now + 30), 'just now');          // a clock a little ahead still reads sensibly
  assert.equal(U.ago(now - 120), '2m ago');
  assert.equal(U.ago(now - 3 * 3600), '3h ago');
  assert.equal(U.ago(now - 2 * 86400), '2d ago');
});
