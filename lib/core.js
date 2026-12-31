// Pure helpers: hashing, file naming, HTML -> Markdown, inbox parsing.
// Evaluates to an object. Must not touch the file system or Notes.
(function () {
  'use strict';

  // ---------- hashing and naming ----------

  function utf8(str) {
    return unescape(encodeURIComponent(str.toWellFormed ? str.toWellFormed() : str));
  }

  function sha1(str) {
    const s = utf8(str), n = s.length;
    const w = new Array((((n + 8) >> 6) + 1) * 16).fill(0);
    for (let i = 0; i < n; i++) w[i >> 2] |= s.charCodeAt(i) << (24 - (i % 4) * 8);
    w[n >> 2] |= 0x80 << (24 - (n % 4) * 8);
    w[w.length - 1] = n * 8;
    const rol = (x, k) => (x << k) | (x >>> (32 - k));
    let h = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0];
    for (let o = 0; o < w.length; o += 16) {
      const x = w.slice(o, o + 16);
      let [a, b, c, d, e] = h;
      for (let i = 0; i < 80; i++) {
        if (i >= 16) x[i] = rol(x[i - 3] ^ x[i - 8] ^ x[i - 14] ^ x[i - 16], 1);
        const [f, k] = i < 20 ? [(b & c) | (~b & d), 0x5a827999]
          : i < 40 ? [b ^ c ^ d, 0x6ed9eba1]
          : i < 60 ? [(b & c) | (b & d) | (c & d), 0x8f1bbcdc]
          : [b ^ c ^ d, 0xca62c1d6];
        const t = (rol(a, 5) + f + e + k + x[i]) | 0;
        e = d; d = c; c = rol(b, 30); b = a; a = t;
      }
      h = [h[0] + a, h[1] + b, h[2] + c, h[3] + d, h[4] + e].map(v => v | 0);
    }
    return h.map(v => (v >>> 0).toString(16).padStart(8, '0')).join('');
  }

  const idHash = id => sha1(id).slice(0, 8);

  // Limits: 80 characters, and 200 UTF-8 bytes because Android file systems
  // cap names at 255 bytes (a Hangul or Han character takes 3).
  function sanitize(name) {
    const clean = String(name || '').normalize('NFC')
      .replace(/[\u0000-\u001f\u007f-\u009f\u200e\u200f\u2028-\u202e\u2066-\u2069]/g, ' ')
      .replace(/[\/\\:*?"<>|]/g, '')
      .replace(/\s+/g, ' ')
      .replace(/^[. ]+/, '');
    let out = '', bytes = 0, count = 0;
    for (const ch of clean) {
      const size = utf8(ch).length;
      if (count + 1 > 80 || bytes + size > 200) break;
      out += ch; bytes += size; count++;
    }
    return out.replace(/[. ]+$/, '') || 'Untitled';
  }

  // A title must not make an exported note look like a conflict copy.
  function notePath(folders, title, id) {
    const name = sanitize(title).replace(/\.(?=sync-conflict-)/g, '-');
    return folders.map(sanitize).concat(name + '-' + idHash(id) + '.md').join('/');
  }

  // ---------- conflict copies ----------
  // Syncthing: "name.sync-conflict-20261231-101010-ABCDEFG.md".

  const CONFLICT = '.sync-conflict-';
  const isConflictName = name => name.includes(CONFLICT);

  // The name for a second version of a file, next to it. `stamp` is YYYYMMDD-HHMMSS.
  function conflictName(name, stamp, device) {
    const dot = name.lastIndexOf('.'), ext = dot > 0 ? name.slice(dot) : '';
    return (dot > 0 ? name.slice(0, dot) : name).split(CONFLICT)[0] + CONFLICT + stamp + '-' + device + ext;
  }

  // The default macOS file system ignores case and Unicode normalization.
  const samePath = (a, b) => a.normalize('NFC').toLowerCase() === b.normalize('NFC').toLowerCase();

  // ---------- HTML parsing ----------

  const ENTITIES = {
    amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0', copy: '©', reg: '®',
    trade: '™', hellip: '…', mdash: '—', ndash: '–', lsquo: '‘', rsquo: '’', ldquo: '“',
    rdquo: '”', sbquo: '‚', bdquo: '„', laquo: '«', raquo: '»', bull: '•', middot: '·',
    deg: '°', plusmn: '±', times: '×', divide: '÷', euro: '€', pound: '£', yen: '¥',
    cent: '¢', sect: '§', para: '¶', larr: '←', rarr: '→', uarr: '↑', darr: '↓',
    harr: '↔', ne: '≠', le: '≤', ge: '≥', infin: '∞', frac12: '½', ensp: ' ', emsp: ' ',
    thinsp: ' ', shy: '', zwj: '\u200d', zwnj: '\u200c'
  };

  function decode(s) {
    return s.replace(/&(?:#x([0-9a-f]+)|#(\d+)|(\w+));/gi, (all, hex, dec, name) => {
      if (name) return Object.prototype.hasOwnProperty.call(ENTITIES, name) ? ENTITIES[name] : all;
      const cp = hex ? parseInt(hex, 16) : parseInt(dec, 10);
      return cp > 0 && cp <= 0x10ffff && !(cp >= 0xd800 && cp <= 0xdfff) ? String.fromCodePoint(cp) : '\ufffd';
    });
  }

  const VOID = new Set(['br', 'img', 'hr', 'input', 'meta', 'link', 'embed', 'source', 'col', 'wbr']);
  const AUTOCLOSE = {
    li: [['li'], ['ul', 'ol']], p: [['p'], ['li', 'td', 'th', 'blockquote', 'div']],
    tr: [['tr'], ['table']], td: [['td', 'th'], ['tr', 'table']], th: [['td', 'th'], ['tr', 'table']]
  };

  function parse(html) {
    // Drop inline image data first: it can be many megabytes.
    html = html.replace(/data:([\w.+-]+\/[\w.+-]+)?[;,][^"'>]*/g, (_, type) => 'data:' + (type || 'file'));
    const root = { tag: '#root', attrs: {}, kids: [] };
    let stack = [root];
    const re = /<!--[\s\S]*?-->|<![^>]*>|<(\/?)([a-zA-Z][\w:-]*)((?:"[^"]*"|'[^']*'|[^'">])*)>|[^<]+|</g;
    let m;
    while ((m = re.exec(html))) {
      const top = stack[stack.length - 1];
      if (!m[2]) {
        if (!/^<!/.test(m[0])) top.kids.push(decode(m[0]));
        continue;
      }
      const tag = m[2].toLowerCase();
      if (m[1]) {
        if (tag === 'br') { top.kids.push({ tag, attrs: {}, kids: [] }); continue; }
        for (let i = stack.length - 1; i > 0; i--) {
          if (stack[i].tag === tag) { stack = stack.slice(0, i); break; }
        }
        continue;
      }
      if (AUTOCLOSE[tag]) {
        const [targets, barriers] = AUTOCLOSE[tag];
        for (let i = stack.length - 1; i > 0 && !barriers.includes(stack[i].tag); i--) {
          if (targets.includes(stack[i].tag)) { stack = stack.slice(0, i); break; }
        }
      }
      const attrs = {};
      m[3].replace(/([^\s=\/"']+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"']+)))?/g, (_, k, a, b, c) => {
        attrs[k.toLowerCase()] = decode(a !== undefined ? a : b !== undefined ? b : c || '');
        return '';
      });
      const node = { tag, attrs, kids: [] };
      stack[stack.length - 1].kids.push(node);
      if (!VOID.has(tag) && !/\/\s*$/.test(m[3])) stack.push(node);
    }
    return root;
  }

  // ---------- inline rendering ----------
  // Inline content is flattened to segments {t, m: marks, code, size, raw},
  // so split or nested formatting tags still give clean Markdown.

  const RANK = m => (m[0] === 'a' ? 0 : 'bis'.indexOf(m) + 1);
  const withMark = (marks, m) =>
    marks.includes(m) || (m[0] === 'a' && marks.some(x => x[0] === 'a')) ? marks
      : marks.concat(m).sort((x, y) => RANK(x) - RANK(y));

  function derive(n, ctx) {
    const c = Object.assign({}, ctx), style = (n.attrs.style || '').toLowerCase();
    const add = m => { c.m = withMark(c.m, m); };
    if (!c.heading && (/^(b|strong)$/.test(n.tag) || /font-weight:\s*(bold|[6-9]00)/.test(style))) add('b');
    if (/^(i|em)$/.test(n.tag) || /font-style:\s*italic/.test(style)) add('i');
    if (/^(s|strike|del)$/.test(n.tag) || /text-decoration[^;]*line-through/.test(style)) add('s');
    if (/^(tt|code|kbd|samp)$/.test(n.tag) ||
        /courier|menlo|monaco|monospace/i.test((n.attrs.face || '') + ' ' + (/font-family:[^;]*/.exec(style) || ''))) c.code = true;
    if (n.tag === 'a' && n.attrs.href && !/^\s*javascript:/i.test(n.attrs.href)) add('a' + n.attrs.href.trim());
    const size = /font-size:\s*([\d.]+)px/.exec(style);
    if (size) c.size = parseFloat(size[1]);
    return c;
  }

  const isWord = ch => ch !== undefined && /[\p{L}\p{N}]/u.test(ch);

  function escapeText(text, inLink) {
    return text.split(/(https?:\/\/\S+)/).map((part, i) => {
      if (i % 2 && !inLink) return part;
      part = part.replace(/\\(?=[!-\/:-@\[-`{-~])/g, '\\\\')
        .replace(/[*`]/g, '\\$&')
        .replace(/_/g, (c, at, s) => (isWord(s[at - 1]) && isWord(s[at + 1]) ? c : '\\_'))
        .replace(/~~/g, '\\~~')
        .replace(/<(?=[A-Za-z\/!?])/g, '\\<')
        .replace(/&(?=#?\w+;)/g, '\\&');
      return inLink ? part.replace(/[\[\]]/g, '\\$&') : part.replace(/\](?=[(\[])/g, '\\]');
    }).join('');
  }

  const escapeLineStart = s => s
    .replace(/^(#{1,6}(?=\s|$)|>|[-+](?=\s|$)|-{3,}$|={3,}$)/, '\\$1')
    .replace(/^(\d{1,9})([.)])(?=\s|$)/, '$1\\$2');

  function codeSpan(t) {
    const longest = Math.max(0, ...(t.match(/`+/g) || []).map(x => x.length));
    const ticks = '`'.repeat(longest + 1), pad = /^`|`$/.test(t) ? ' ' : '';
    return ticks + pad + t + pad + ticks;
  }

  const hrefOf = m => m.slice(1).replace(/[\s()<>]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase().padStart(2, '0'));

  function inline(segs) {
    // Split off surrounding whitespace, so markers always touch text.
    let ps = [];
    for (const s of segs) {
      const t = s.raw ? s.t : (s.code ? s.t.replace(/[\r\n]+/g, ' ') : s.t.replace(/[ \t\r\n\f]+/g, ' ')).replace(/\u00a0/g, ' ');
      const [, lead, body, tail] = /^(\s*)([\s\S]*?)(\s*)$/.exec(t);
      const ws = x => { if (x && !(ps.length && ps[ps.length - 1].ws)) ps.push({ ws: true, t: x, m: [] }); };
      ws(lead);
      if (body) { ps.push({ t: body, m: s.m, code: s.code, raw: s.raw }); ws(tail); }
    }
    ps.forEach((p, i) => {
      const a = ps[i - 1], b = ps[i + 1];
      if (p.ws && a && b) { p.m = a.m.filter(x => b.m.includes(x)); p.code = !!(a.code && b.code); }
    });
    const merged = [];
    for (const p of ps) {
      const last = merged[merged.length - 1];
      if (last && !last.ws && !p.raw && !last.raw && !!last.code === !!p.code && last.m.join('\n') === p.m.join('\n')) last.t += p.t;
      else merged.push(Object.assign({}, p));
    }

    let out = '';
    const open = [];
    const close = k => { while (open.length > k) out += open.pop().end; };
    merged.forEach((p, i) => {
      const keep = open.findIndex(o => !p.m.includes(o.m));
      if (keep >= 0) close(keep);
      if (p.ws) { out += p.t; return; } // never opens a marker
      const link = p.m.find(m => m[0] === 'a'), next = merged[i + 1];
      if (link && p.m.length === 1 && !open.length && !p.code && p.t === link.slice(1) &&
          /^https?:\/\/[^\s<>]+$/.test(p.t) && !(next && next.m.includes(link))) {
        out += '<' + p.t + '>';
        return;
      }
      for (const m of p.m) {
        if (open.some(o => o.m === m)) continue;
        // Use underscores next to an asterisk, where a run would be ambiguous.
        const star = /(^|[^\\])\*$/.test(out);
        const mark = m === 'b' ? (star ? '__' : '**') : m === 'i' ? (star ? '_' : '*') : '~~';
        out += m[0] === 'a' ? '[' : mark;
        open.push({ m, end: m[0] === 'a' ? '](' + hrefOf(m) + ')' : mark });
      }
      out += p.raw ? p.t : p.code ? codeSpan(p.t) : escapeText(p.t, !!link);
    });
    close(0);
    return out.replace(/^[ \t]+|[ \t]+$/g, '');
  }

  // ---------- block rendering ----------

  const BLOCK = /^(div|p|h[1-6]|ul|ol|li|table|blockquote|pre|hr|section|article|header|footer|figure|figcaption|dl|dt|dd|body|html|center|address)$/;
  const SKIP = /^(script|style|head|title|meta|link|template|source|col|colgroup)$/;
  const BASE = { m: [], code: false, size: 0 };

  function attachmentLabel(n) {
    const a = n.attrs, src = a.src || a.data || '';
    const type = /^data:(.*)/.exec(src);
    const file = type || /^(cid|blob):/.test(src) ? '' : src.split(/[?#]/)[0].split('/').pop();
    return placeholder(a.alt || a.title || a.name || (type && type[1]) || file || a.type || (n.tag === 'img' ? 'image' : n.tag));
  }
  const placeholder = name => '[attachment: ' + String(name).replace(/[\s\[\]]+/g, ' ').trim() + ']';

  function isAttachment(n) {
    return /^(img|video|audio|embed|iframe)$/.test(n.tag) ||
      (n.tag === 'object' && (n.attrs.data || n.attrs.type) && !n.kids.some(k => k.tag));
  }

  function emitLines(run, out) {
    const lines = [[]];
    let sawBreak = false;
    for (const s of run) {
      if (s.br) { sawBreak = true; lines[lines.length - 1].code = s.code; lines.push([]); }
      else lines[lines.length - 1].push(s);
    }
    const blank = line => line.every(s => !s.t.trim());
    if (blank(lines[lines.length - 1])) lines.pop();
    if (!lines.length && !sawBreak) return;
    for (const line of lines) {
      const solid = line.filter(s => s.t.trim());
      if (!solid.length) { out.push(line.code ? { k: 'code', text: '' } : { k: 'blank' }); continue; }
      if (solid.every(s => s.code && !s.raw && !s.m.some(m => m[0] === 'a'))) {
        out.push({ k: 'code', text: line.map(s => s.t).join('').replace(/[\r\n]+/g, '').replace(/\u00a0/g, ' ').replace(/\s+$/, '') });
        continue;
      }
      // Notes writes the title and heading styles as large text.
      const size = Math.min(...solid.map(s => s.size || 0));
      if (size >= 18) {
        const text = inline(line.map(s => Object.assign({}, s, { m: s.m.filter(m => m !== 'b') })));
        out.push({ k: 'head', text: (size >= 24 ? '# ' : '## ') + text });
      } else {
        const bare = inline(line);
        out.push({ k: 'text', bare, text: escapeLineStart(bare) });
      }
    }
  }

  function blocks(nodes, ctx) {
    const out = [];
    let run = [];
    const flush = () => { if (run.length) emitLines(run, out); run = []; };
    const walk = (list, c) => {
      for (const n of list) {
        if (typeof n === 'string') { run.push(Object.assign({ t: n }, c)); continue; }
        const tag = n.tag;
        if (SKIP.test(tag) || tag === 'input') continue;
        if (tag === 'br') { run.push({ br: true, code: c.code }); continue; }
        if (isAttachment(n)) { run.push({ t: attachmentLabel(n), raw: true, m: [], size: 0 }); continue; }
        if (!BLOCK.test(tag)) { walk(n.kids, derive(n, c)); continue; }
        flush();
        if (/^h[1-6]$/.test(tag)) {
          const inner = blocks(n.kids, Object.assign({}, c, { heading: true, size: 0, m: c.m.filter(m => m !== 'b') }));
          const text = inner.filter(b => b.text && b.k !== 'list').map(b => (b.k === 'code' ? codeSpan(b.text.trim()) : b.bare || b.text)).join(' ');
          if (text) out.push({ k: 'head', text: '#'.repeat(+tag[1]) + ' ' + text });
          out.push(...inner.filter(b => b.k === 'list'));
        } else if (tag === 'ul' || tag === 'ol') {
          const text = renderList(n, c);
          if (text) out.push({ k: 'list', text });
        } else if (tag === 'table') {
          const text = renderTable(n, c);
          if (text) out.push({ k: 'table', text });
        } else if (tag === 'blockquote') {
          const text = join(blocks(n.kids, c));
          if (text) out.push({ k: 'quote', text: text.split('\n').map(l => (l ? '> ' + l : '>')).join('\n') });
        } else if (tag === 'pre') {
          out.push({ k: 'fence', text: rawText(n).replace(/\u00a0/g, ' ').replace(/^\n|\s+$/g, '') });
        } else if (tag === 'hr') {
          out.push({ k: 'hr', text: '---' });
        } else {
          walk(n.kids, derive(n, c));
          flush();
          if (tag === 'p') out.push({ k: 'blank' });
        }
      }
    };
    walk(nodes, ctx);
    flush();
    return out;
  }

  const rawText = n => (typeof n === 'string' ? n : n.tag === 'br' ? '\n' : isAttachment(n) ? attachmentLabel(n) : n.kids.map(rawText).join(''));

  function fence(text) {
    const longest = Math.max(2, ...(text.match(/`+/g) || []).map(x => x.length));
    const ticks = '`'.repeat(longest + 1);
    return ticks + '\n' + text + '\n' + ticks;
  }

  function join(list, tight) {
    const done = [];
    for (let i = 0; i < list.length; i++) {
      const b = list[i];
      if (b.k === 'fence') { done.push({ k: 'fence', text: fence(b.text) }); continue; }
      if (b.k !== 'code') { done.push(b); continue; }
      const code = [b.text];
      while (list[i + 1] && list[i + 1].k === 'code') code.push(list[++i].text);
      while (code.length && !code[0]) code.shift();
      while (code.length && !code[code.length - 1]) code.pop();
      if (!code.length) done.push({ k: 'blank' });
      else if (code.length === 1) done.push({ k: 'text', text: codeSpan(code[0].trim()) });
      else done.push({ k: 'fence', text: fence(code.join('\n')) });
    }
    let out = '', prev = null, gap = false;
    for (const b of done) {
      if (b.k === 'blank') { gap = true; continue; }
      if (prev) out += gap ? '\n\n' : prev === 'text' && b.k === 'text' ? '  \n' : tight && b.k === 'list' ? '\n' : '\n\n';
      out += b.text;
      prev = b.k; gap = false;
    }
    return out;
  }

  // true / false for a checklist item, null for a plain item.
  function checkState(li, list) {
    const cls = ' ' + (li.attrs.class || '').toLowerCase() + ' ';
    const flag = li.attrs['data-checked'] || li.attrs['aria-checked'];
    if (flag !== undefined) return flag !== 'false';
    const find = n => (n.kids || []).reduce((hit, k) => hit || (k.tag === 'input' && /checkbox/i.test(k.attrs.type || '') ? k
      : k.tag && !/^(ul|ol)$/.test(k.tag) ? find(k) : null), null);
    const box = find(li);
    if (box) return 'checked' in box.attrs;
    if (/[\s-](unchecked|todo)\s/.test(cls)) return false;
    if (/[\s-](checked|done|completed)\s/.test(cls)) return true;
    return /check-?list|todo/i.test(list.attrs.class || '') ? false : null;
  }

  function renderList(list, ctx) {
    const items = [];
    let num = parseInt(list.attrs.start, 10);
    if (!(num >= 0)) num = 1;
    for (const n of list.kids) {
      if (typeof n === 'string' && !n.trim()) continue;
      if (n.tag === 'ul' || n.tag === 'ol') { // Notes nests lists beside the item, not inside it
        const sub = renderList(n, ctx), last = items[items.length - 1];
        if (!sub) continue;
        if (last) last.text += (last.text ? '\n' : '') + sub;
        else items.push({ mark: list.tag === 'ol' ? num++ + '. ' : '- ', box: '', text: sub });
        continue;
      }
      const check = n.tag === 'li' ? checkState(n, list) : null;
      items.push({
        mark: list.tag === 'ol' && check === null ? num++ + '. ' : '- ',
        box: check === null ? '' : check ? '[x] ' : '[ ] ',
        text: join(blocks(n.tag === 'li' ? n.kids : [n], n.tag === 'li' ? derive(n, ctx) : ctx), true)
      });
    }
    return items.map(i => (i.mark + i.box + i.text).replace(/\n(?=[^\n])/g, '\n' + ' '.repeat(i.mark.length)).trimEnd()).join('\n');
  }

  function renderTable(table, ctx) {
    const rows = [];
    const collect = n => n.kids.forEach(k => {
      if (k.tag === 'tr') {
        rows.push(k.kids.filter(c => c.tag === 'td' || c.tag === 'th').map(c =>
          join(blocks(c.kids, Object.assign({}, ctx, { size: 0 }))).replace(/ *\n+/g, '<br>').replace(/\|/g, '\\|')));
      } else if (k.tag && k.tag !== 'table') collect(k);
    });
    collect(table);
    const width = Math.max(0, ...rows.map(r => r.length));
    if (!width) return '';
    const line = r => '| ' + Array.from({ length: width }, (_, i) => r[i] || '').join(' | ') + ' |';
    return [line(rows[0]), '|' + ' --- |'.repeat(width), ...rows.slice(1).map(line)].join('\n');
  }

  function htmlToMarkdown(html, attachmentNames) {
    const tree = parse(String(html || ''));
    let md = join(blocks(tree.kids, BASE));
    // Files other than images leave no trace in the HTML, so list them last.
    const hasImage = /<img\b/i.test(html || '');
    const extra = (attachmentNames || []).filter(n => n && !(hasImage && /\.(png|jpe?g|gif|heic|heif|webp|tiff?|bmp|svg)$/i.test(n)));
    if (extra.length) md += (md ? '\n\n' : '') + extra.map(placeholder).join('  \n');
    return md;
  }

  function renderFile(note) {
    return ['---',
      'title: ' + JSON.stringify(note.title || ''),
      'folder: ' + JSON.stringify(note.folders.join('/')),
      'modified: ' + new Date(note.modified).toISOString(),
      'note_id: ' + JSON.stringify(note.id),
      '---', '', htmlToMarkdown(note.html, note.attachments), ''].join('\n');
  }

  // ---------- inbox ----------

  function splitHeader(text) {
    text = text.replace(/^\ufeff/, '').replace(/\r\n?/g, '\n');
    const unquote = v => { try { return String(JSON.parse(v)); } catch (e) { return v.replace(/^['"]|['"]$/g, ''); } };
    let m = /^---\n([\s\S]*?)\n---(?:\n|$)/.exec(text);
    const id = m && /^note_id:[ \t]*(\S.*?)[ \t]*$/m.exec(m[1]);
    if (id) return { id: unquote(id[1]), content: text.slice(m[0].length) };
    m = /^\s*<!--[^>]*?\bnote_id:\s*(\S+?)\s*-->[ \t]*\n?/.exec(text);
    if (m) return { id: unquote(m[1]), content: text.slice(m[0].length) };
    return { id: null, content: text };
  }

  function hashFromName(name) {
    const m = /-([0-9a-f]{8})(?:\.sync-conflict-[\w-]+)?\.(?:md|markdown|txt)$/i.exec(name);
    return m ? m[1].toLowerCase() : null;
  }

  const isInboxName = name => !name.startsWith('.') && !name.startsWith('~syncthing~') && /\.(md|markdown|txt)$/i.test(name);

  const escapeHtml = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

  function textToHtml(content, withTitle, titleSuffix) {
    const lines = content.replace(/^(?:[ \t]*\n)+/, '').trimEnd().split('\n');
    const html = lines.map(l => '<div>' + (l.trim() ? escapeHtml(l).replace(/^[ \t]+/, w => w.replace(/\t/g, '    ').replace(/ /g, '&nbsp;')) : '<br>') + '</div>');
    if (withTitle) html[0] = '<div><h1>' + escapeHtml(lines[0].trim().replace(/^#{1,6}\s+/, '') + (titleSuffix || '')) + '</h1></div>';
    return html.join('\n');
  }

  return { sha1, idHash, sanitize, notePath, samePath, htmlToMarkdown, renderFile, splitHeader, hashFromName, isInboxName, textToHtml, isConflictName, conflictName };
})()
