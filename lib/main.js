// Sync engine, started by bin/notes-sync through osascript (JXA).
// Output holds counts and error numbers only, never titles, paths or bodies.
// Exit codes: 0 ok, 1 some items failed, 2 aborted, 3 Automation permission denied.
ObjC.import('Foundation');
ObjC.import('stdlib');
ObjC.import('stdio');
ObjC.import('unistd');

const fm = $.NSFileManager.defaultManager;
const env = name => ObjC.unwrap($.NSProcessInfo.processInfo.environment.objectForKey(name)) || '';

// Errors made with fail() have messages that are safe to log.
const fail = message => Object.assign(new Error(message), { safe: true });

const fs = {
  read(path) {
    const s = $.NSString.stringWithContentsOfFileEncodingError($(path), $.NSUTF8StringEncoding, null);
    return s.isNil() ? null : ObjC.unwrap(s);
  },
  exists: path => fm.fileExistsAtPath($(path)),
  mkdir(path) {
    if (!fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError($(path), true, $(), null)) throw fail('cannot create a directory');
  },
  list: path => (ObjC.deepUnwrap(fm.contentsOfDirectoryAtPathError($(path), null)) || []),
  // Does not follow symbolic links.
  info(path) {
    const a = fm.attributesOfItemAtPathError($(path), null);
    if (a.isNil()) return null;
    return {
      regular: ObjC.unwrap(a.objectForKey('NSFileType')) === 'NSFileTypeRegular',
      modified: a.objectForKey('NSFileModificationDate').timeIntervalSince1970 * 1000,
      size: Number(ObjC.unwrap(a.objectForKey('NSFileSize')))
    };
  },
  rename(from, to) { if ($.rename(from, to) !== 0) throw fail('cannot rename a file'); },
  remove(path) { if (this.info(path) && $.unlink(path) !== 0) throw fail('cannot delete a file'); },
  // The temp file is in .state, which Syncthing ignores, on the same volume.
  write(path, text) {
    const tmp = STATE + '/write.tmp';
    if (!$(text).writeToFileAtomicallyEncodingError($(tmp), false, $.NSUTF8StringEncoding, null)) throw fail('cannot write a file');
    this.rename(tmp, path);
  }
};

const load = path => {
  const src = fs.read(path);
  if (src === null) throw fail('program file missing; run install.sh again');
  return (0, eval)(src);
};

const ROOT = env('NOTES_SYNC_DIR'), LIB = env('NOTES_SYNC_LIB');
const NOTES = ROOT + '/notes', INBOX = ROOT + '/inbox', DONE = INBOX + '/.done', STATE = ROOT + '/.state';
const STATE_FILE = STATE + '/state.json', LEDGER_FILE = STATE + '/imported.json';
const INBOX_FOLDER = 'Android에서';
const core = load(LIB + '/core.js');
let gatewayCache = null;
const gateway = () => gatewayCache || (gatewayCache = load(env('NOTES_SYNC_GATEWAY') || LIB + '/gateway.js')(fail));

function print(line) {
  const stamp = new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().slice(0, 19).replace('T', ' ');
  $.NSFileHandle.fileHandleWithStandardOutput.writeData($(stamp + ' ' + line + '\n').dataUsingEncoding($.NSUTF8StringEncoding));
}

const HINTS = {
  '-1743': 'Automation permission denied: allow access to Notes in System Settings > Privacy & Security > Automation',
  '-1712': 'Notes did not answer in time',
  '-600': 'Notes is not running and could not be started',
  '-609': 'lost the connection to Notes',
  '-1728': 'Notes could not find an item'
};
function errorNumber(e) {
  if (typeof e.errorNumber === 'number') return e.errorNumber;
  const m = /\((-\d+)\)\s*$/.exec(String(e.message || ''));
  return m ? Number(m[1]) : null;
}
// Unknown messages can quote note text, so they are not logged.
function describe(e) {
  if (e.safe) return e.message;
  const n = errorNumber(e);
  return n !== null ? 'AppleScript error ' + n + (HINTS[n] ? ' (' + HINTS[n] + ')' : '') : 'internal ' + e.name + ' at line ' + e.line;
}
const isFatal = e => [-1743, -1712, -600, -609].includes(errorNumber(e));

// ---------- state ----------

function readJson(path) {
  try { return JSON.parse(fs.read(path)); } catch (e) { return null; }
}

function loadState() {
  const s = readJson(STATE_FILE);
  if (s && s.version === 1 && s.notes) return s;
  // Missing or damaged: find our files again by their header, so that notes
  // deleted in the meantime are still cleaned up.
  const notes = {};
  for (const p of ObjC.deepUnwrap(fm.subpathsAtPath($(NOTES))) || []) {
    if (!/-[0-9a-f]{8}\.md$/.test(p)) continue;
    const id = core.splitHeader(fs.read(NOTES + '/' + p) || '').id;
    if (id && p.endsWith('-' + core.idHash(id) + '.md') && !notes[id]) notes[id] = { modified: 0, path: p.normalize('NFC') };
  }
  return { version: 1, notes, last: null };
}
const saveState = s => fs.write(STATE_FILE, JSON.stringify(s));

function removeExport(state, id) {
  const path = state.notes[id].path;
  fs.remove(NOTES + '/' + path);
  delete state.notes[id];
  pruneFolders(path);
}
function pruneFolders(path) { // rmdir only succeeds on empty folders
  for (let d = path.split('/').slice(0, -1); d.length; d.pop()) if ($.rmdir(NOTES + '/' + d.join('/')) !== 0) break;
}

// ---------- export ----------

function runExport() {
  const gw = gateway(), state = loadState();
  const snap = gw.snapshot(), now = Date.now();
  if (!snap.ids.length) throw fail('Notes returned zero notes; nothing was changed');
  const count = { total: snap.ids.length, written: 0, unchanged: 0, deleted: 0, locked: 0, unfiled: 0, errors: 0 };

  const place = new Map();
  for (const f of snap.folders) for (const id of f.ids) {
    const old = place.get(id);
    if (!old || f.trash || (!old.trash && f.path.length > old.path.length)) place.set(id, f);
  }

  const attempt = fn => {
    try { fn(); } catch (e) {
      if (isFatal(e)) { saveState(state); throw e; }
      count.errors++;
      print('export: ERROR ' + describe(e));
    }
  };

  const present = new Set(snap.ids), live = [];
  snap.ids.forEach((id, i) => {
    const where = place.get(id);
    if (snap.locked[i] || (where && where.trash)) {
      if (snap.locked[i]) count.locked++;
      if (state.notes[id]) attempt(() => { removeExport(state, id); count.deleted++; });
    } else if (!where) count.unfiled++; // probably being moved: decide next time
    else live.push({ id, title: snap.names[i] || '', modified: snap.modified[i], folders: where.path });
  });

  // Many notes vanishing at once usually means an account went offline.
  const exported = Object.keys(state.notes), gone = exported.filter(id => !present.has(id));
  if (gone.length >= 20 && gone.length > exported.length / 2 && env('NOTES_SYNC_ALLOW_MASS_DELETE') !== '1') {
    saveState(state);
    throw fail(gone.length + ' of ' + exported.length + ' exported notes vanished; kept their files. If intended, run once with NOTES_SYNC_ALLOW_MASS_DELETE=1');
  }
  gone.forEach(id => attempt(() => { removeExport(state, id); count.deleted++; }));

  live.sort((a, b) => b.modified - a.modified);
  let sinceSave = 0;
  for (const note of live) attempt(() => {
    const old = state.notes[note.id];
    let path = core.notePath(note.folders, note.title, note.id);
    if (old && core.samePath(old.path, path)) path = old.path;
    if (old && old.modified === note.modified && old.path === path && fs.exists(NOTES + '/' + path)) { count.unchanged++; return; }

    if (gw.isLocked(note.id)) { // locked since the snapshot
      count.locked++;
      if (old) { removeExport(state, note.id); count.deleted++; }
      return;
    }
    note.html = gw.body(note.id);
    if (typeof note.html !== 'string') throw fail('a note returned no body');
    try { note.attachments = gw.attachmentNames(note.id); } catch (e) { if (isFatal(e)) throw e; note.attachments = []; }

    const text = core.renderFile(note), full = NOTES + '/' + path;
    if (fs.read(full) === text) count.unchanged++;
    else {
      fs.mkdir(full.slice(0, full.lastIndexOf('/')));
      fs.write(full, text);
      count.written++;
    }
    // Dates have one-second precision: re-check notes edited just now.
    state.notes[note.id] = { modified: now - note.modified < 2000 ? 0 : note.modified, path };
    if (old && old.path !== path) { fs.remove(NOTES + '/' + old.path); pruneFolders(old.path); }
    if (++sinceSave >= 25) { saveState(state); sinceSave = 0; } // a timeout keeps progress
  });

  state.last = { at: new Date().toISOString(), count };
  saveState(state);
  print('export: ' + Object.keys(count).map(k => k + '=' + count[k]).join(' '));
  return count.errors ? 1 : 0;
}

// ---------- import ----------

function findTarget(state, name, header) {
  if (header.id && state.notes[header.id]) return header.id;
  const hash = core.hashFromName(name);
  const hits = hash ? Object.keys(state.notes).filter(id => core.idHash(id) === hash) : [];
  return hits.length === 1 ? hits[0] : null;
}

// Setting a note's body drops its attachments, so those notes are not touched.
function canAppend(id) {
  try { return !gateway().isLocked(id) && gateway().attachmentCount(id) === 0; } catch (e) {
    if (errorNumber(e) === -1728) return false;
    throw e;
  }
}

function runImport() {
  const count = { created: 0, appended: 0, waiting: 0, errors: 0 };
  const names = fs.list(INBOX).filter(core.isInboxName).sort();
  if (names.length) {
    const state = loadState(), ledger = readJson(LEDGER_FILE) || {};
    for (const name of names) {
      const path = INBOX + '/' + name;
      try {
        const info = fs.info(path);
        if (!info || !info.regular) continue;
        if (Math.abs(Date.now() - info.modified) < 5000) { count.waiting++; continue; }
        // The ledger prevents a second import if only the move to .done failed.
        const key = core.sha1([name.normalize('NFC'), info.modified, info.size].join('\n'));
        if (!ledger[key]) {
          const text = fs.read(path);
          if (text === null) throw fail('inbox file is not readable UTF-8 text');
          const header = core.splitHeader(text);
          if (!header.content.trim()) { count.waiting++; continue; }
          const target = findTarget(state, name, header);
          if (target && canAppend(target)) {
            gateway().append(target, core.textToHtml(header.content, false));
            count.appended++;
          } else {
            gateway().create(INBOX_FOLDER, core.textToHtml(header.content, true));
            count.created++;
          }
          ledger[key] = 1;
          fs.write(LEDGER_FILE, JSON.stringify(ledger));
        }
        const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 17);
        let dest = DONE + '/' + stamp + '-' + name;
        for (let n = 1; fs.exists(dest); n++) dest = DONE + '/' + stamp + '-' + n + '-' + name;
        fs.rename(path, dest);
        delete ledger[key];
        fs.write(LEDGER_FILE, JSON.stringify(ledger));
      } catch (e) {
        if (isFatal(e)) throw e;
        count.errors++;
        print('import: ERROR file#' + core.idHash(name) + ' ' + describe(e));
      }
    }
  }
  print('import: ' + Object.keys(count).map(k => k + '=' + count[k]).join(' '));
  return count.errors ? 1 : 0;
}

// ---------- status ----------

function runStatus() {
  const s = readJson(STATE_FILE), last = s && s.last;
  const lines = {
    'exported notes': s && s.notes ? Object.keys(s.notes).length : 0,
    'locked notes skipped': last ? last.count.locked : 0,
    'errors in last export': last ? last.count.errors : 0,
    'inbox pending': fs.list(INBOX).filter(core.isInboxName).length,
    'inbox done': fs.list(DONE).filter(n => !n.startsWith('.')).length,
    'last finished export': last ? last.at : 'never'
  };
  const text = Object.keys(lines).map(k => k + ': ' + lines[k]).join('\n') + '\n';
  $.NSFileHandle.fileHandleWithStandardOutput.writeData($(text).dataUsingEncoding($.NSUTF8StringEncoding));
  return 0;
}

function run(argv) {
  let code = 0;
  const step = (name, fn) => {
    try { code = Math.max(code, fn()); return true; } catch (e) {
      print(name + ': ERROR ' + describe(e));
      code = errorNumber(e) === -1743 ? 3 : 2;
      return false;
    }
  };
  if (argv[0] === 'status') step('status', runStatus);
  else {
    const ready = step('setup', () => { [NOTES, DONE, STATE].forEach(fs.mkdir); return 0; });
    if (ready && argv[0] === 'export') step('export', runExport);
    if (ready && argv[0] === 'import') step('import', runImport);
    if (ready && argv[0] === 'run' && step('export', runExport)) step('import', runImport);
  }
  $.exit(code);
}
