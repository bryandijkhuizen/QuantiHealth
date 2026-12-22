/* Kleine lokale weergave voor de .dc.html-bestanden, zodat ze zonder canvas in een browser openen. Geen productiecode. */
(function () {
  const get = (p, s) => { p = p.trim(); if (p === 'true') return true; if (p === 'false') return false; return p.split('.').reduce((o, k) => (o == null ? o : o[k]), s); };
  const one = /^\s*\{\{([^}]+)\}\}\s*$/, all = /\{\{([^}]+)\}\}/g;
  const fill = (t, s) => t.replace(all, (_, p) => { const v = get(p, s); return v == null ? '' : v; });
  window.DCLogic = class { constructor(p) { this.props = p || {}; this.state = {}; } setState(u) { const n = typeof u === 'function' ? u(this.state) : u; if (n) { this.state = Object.assign({}, this.state, n); this._draw && this._draw(); } } forceUpdate() { this._draw(); } renderVals() { return {}; } };
  function build(n, s, out) {
    if (n.nodeType === 3) { out.appendChild(document.createTextNode(fill(n.data, s))); return; }
    if (n.nodeType !== 1) return;
    const kids = (sc, to) => n.childNodes.forEach((c) => build(c, sc, to));
    if (n.localName === 'sc-for') { (get(n.getAttribute('list').match(one)[1], s) || []).forEach((x, i) => kids(Object.assign({}, s, { [n.getAttribute('as')]: x, $index: i }), out)); return; }
    if (n.localName === 'sc-if') { if (get(n.getAttribute('value').match(one)[1], s)) kids(s, out); return; }
    const e = n.cloneNode(false); e._h = {};
    for (const a of Array.from(n.attributes)) {
      const m = a.value.match(one);
      if (/^on/.test(a.name) && m) { e.removeAttribute(a.name); e._h[a.name] = get(m[1], s); } else if (a.value.includes('{{')) e.setAttribute(a.name, fill(a.value, s));
    }
    kids(s, e); out.appendChild(e);
  }
  const wire = (e) => { for (const k in e._h || {}) e[k] = e._h[k]; e.childNodes.forEach(wire); };
  function morph(a, b) {
    const A = Array.from(a.childNodes), B = Array.from(b.childNodes);
    B.forEach((y, i) => {
      const x = A[i];
      if (!x) { a.appendChild(y); wire(y); } else if (x.nodeType !== y.nodeType || x.nodeName !== y.nodeName) { a.replaceChild(y, x); wire(y); } else if (x.nodeType === 3) { if (x.data !== y.data) x.data = y.data; } else {
        for (const t of Array.from(x.attributes)) if (!y.hasAttribute(t.name)) x.removeAttribute(t.name);
        for (const t of Array.from(y.attributes)) if (x.getAttribute(t.name) !== t.value) x.setAttribute(t.name, t.value);
        for (const k in y._h || {}) x[k] = y._h[k];
        morph(x, y);
      }
    });
    A.slice(B.length).forEach((x) => x.remove());
  }
  document.addEventListener('DOMContentLoaded', () => {
    const dc = document.querySelector('x-dc'), h = dc.querySelector('helmet');
    Array.from(h.children).forEach((c) => document.head.appendChild(c)); h.remove();
    const tpl = document.createElement('div'); tpl.append(...dc.childNodes); dc.style.display = 'block';
    const C = new Function('DCLogic', document.querySelector('script[data-dc-script]').textContent + '\nreturn Component;')(window.DCLogic), c = new C({});
    c._draw = () => { const f = document.createElement('div'), v = c.renderVals(); tpl.childNodes.forEach((n) => build(n, v, f)); morph(dc, f); };
    c._draw(); if (c.componentDidMount) c.componentDidMount();
  });
})();
