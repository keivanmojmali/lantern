// Small helpers shared by the other modules.
const U = (() => {
  const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const basename = p => p.split('/').pop();
  const dirname = p => p.slice(0, p.lastIndexOf('/')) || '/';
  const post = m => { try { window.webkit.messageHandlers.lantern.postMessage(JSON.stringify(m)); } catch (e) { console.log('post', m); } };
  function el(tag, attrs = {}, ...kids) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (k === 'class') e.className = v; else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
      else if (v !== false && v != null) e.setAttribute(k, v === true ? '' : v);
    }
    for (const k of kids.flat()) if (k != null) e.append(k.nodeType ? k : document.createTextNode(k));
    return e;
  }
  /** "just now", "5m ago", "3h ago", "2d ago" for a unix timestamp in seconds. */
  function ago(ts) {
    const s = Math.floor(Date.now() / 1000 - ts);
    return s < 60 ? 'just now' : s < 3600 ? Math.floor(s / 60) + 'm ago' : s < 86400 ? Math.floor(s / 3600) + 'h ago' : Math.floor(s / 86400) + 'd ago';
  }
  return { esc, basename, dirname, post, el, ago };
})();
if (typeof module !== 'undefined') module.exports = U;
