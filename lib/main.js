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
      directory: ObjC.unwrap(a.objectForKey('NSFileType')) === 'NSFileTypeDirectory',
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
// Optional second copy for the iPhone and iPad app; empty when disabled.
const ICLOUD = env('NOTES_SYNC_ICLOUD_DIR').replace(/\/+$/, '');
const CLOUD_NOTES = ICLOUD + '/notes', CLOUD_INBOX = ICLOUD + '/inbox', CLOUD_FILE = STATE + '/icloud.json';
const INBOX_FOLDER = 'Android에서';
// Retired conflict copies, next to notes/ and inbox/. The apps use the same folder.
const ARCHIVE = '/.conflicts-resolved';
const CONFLICT_MARK = ' (충돌 사본)';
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
    if (!/-[0-9a-f]{8}\.md$/.test(p) || core.isConflictName(p.slice(p.lastIndexOf('/') + 1))) continue;
    const id = core.splitHeader(fs.read(NOTES + '/' + p) || '').id;
    if (id && p.endsWith('-' + core.idHash(id) + '.md') && !notes[id]) notes[id] = { modified: 0, path: p.normalize('NFC') };
  }
  return { version: 1, notes, last: null };
}
const saveState = s => fs.write(STATE_FILE, JSON.stringify(s));

// Removes exactly one exported file. Conflict copies beside it hold other text,
// so they stay, and so does their folder.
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

// ---------- iCloud Drive ----------

const cloudAvailable = () => ICLOUD !== '' && fs.exists(ICLOUD.slice(0, ICLOUD.lastIndexOf('/')) || '/');

function setupCloud() {
  if (ICLOUD[0] !== '/') throw fail('NOTES_SYNC_ICLOUD_DIR must be an absolute path');
  // Mirroring a folder into itself would delete or duplicate files.
  const real = p => ObjC.unwrap($(p).stringByResolvingSymlinksInPath).normalize('NFC').toLowerCase() + '/';
  const at = ICLOUD.lastIndexOf('/');
  const cloud = fs.exists(ICLOUD) ? real(ICLOUD) : real(ICLOUD.slice(0, at) || '/') + ICLOUD.slice(at + 1).toLowerCase() + '/';
  const root = real(ROOT);
  if (cloud.startsWith(root) || root.startsWith(cloud)) throw fail('NOTES_SYNC_ICLOUD_DIR and NOTES_SYNC_DIR must not contain each other');
  [CLOUD_NOTES, CLOUD_INBOX + '/.done'].forEach(fs.mkdir);
  if (![CLOUD_NOTES, CLOUD_INBOX].every(p => fs.info(p).directory)) throw fail('notes and inbox in the iCloud folder must be real folders');
}

// Older macOS versions show a file that is not downloaded as ".name.icloud".
function placeholderFor(name) {
  const m = /^\.(.+)\.icloud$/.exec(name);
  return m ? m[1] : null;
}

// Newer versions keep the real name; reading such a file would block.
function notDownloaded(path) {
  const v = $.NSURL.fileURLWithPath($(path)).resourceValuesForKeysError($(['NSURLUbiquitousItemDownloadingStatusKey']), null);
  return !v.isNil() && ObjC.unwrap(v.objectForKey('NSURLUbiquitousItemDownloadingStatusKey')) === 'NSURLUbiquitousItemDownloadingStatusNotDownloaded';
}
const requestDownload = path => { fm.startDownloadingUbiquitousItemAtURLError($.NSURL.fileURLWithPath($(path)), null); };

const pathKey = p => p.normalize('NFC').toLowerCase();

// Unlike fs.list, an unreadable folder is an error: it must not look empty.
function readTree(root) {
  const files = new Map(), dirs = new Map();
  const walk = rel => {
    const names = ObjC.deepUnwrap(fm.contentsOfDirectoryAtPathError($(root + rel), null));
    if (!names) throw fail('cannot list a directory');
    for (const name of names) {
      const waiting = placeholderFor(name);
      if (waiting === null && (name.startsWith('.') || name.startsWith('~syncthing~'))) continue;
      const path = rel + '/' + name, info = fs.info(root + path);
      if (!info) continue;
      if (info.directory) { dirs.set(pathKey(path), path); walk(path); continue; }
      const key = pathKey(waiting === null ? path : rel + '/' + waiting);
      if (waiting === null || !files.has(key)) files.set(key, Object.assign(info, { path, waiting: waiting === null ? null : rel + '/' + waiting }));
    }
  };
  walk('');
  return { files, dirs };
}

// Identifies the exact bytes of a file.
function fingerprint(path) {
  const data = $.NSData.dataWithContentsOfFile($(path));
  if (data.isNil()) throw fail('cannot read a file');
  return core.sha1(ObjC.unwrap(data.base64EncodedStringWithOptions(0)));
}

const baseName = path => path.slice(path.lastIndexOf('/') + 1);
const near = (a, b) => Math.abs(a - b) < 1000; // iCloud may round dates

// Moves a file out of the way, into <root>/.conflicts-resolved/<time>/.
function archive(root, path) {
  const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 17), name = baseName(path);
  let dir = root + ARCHIVE + '/' + stamp;
  for (let n = 1; fs.info(dir + '/' + name); n++) dir = root + ARCHIVE + '/' + stamp + '-' + n;
  fs.mkdir(dir);
  fs.rename(path, dir + '/' + name);
}

// Keeps a file that was changed on the iCloud side as a conflict copy beside it.
function keepCloudVersion(path) {
  const d = new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().replace(/[-:]/g, '');
  const stamp = d.slice(0, 8) + '-' + d.slice(9, 15), dir = path.slice(0, path.lastIndexOf('/') + 1);
  let target = dir + core.conflictName(baseName(path), stamp, 'icloud');
  for (let n = 2; fs.info(target); n++) target = dir + core.conflictName(baseName(path), stamp, 'icloud' + n);
  fs.rename(path, target);
}

// For every mirrored file, CLOUD_FILE holds {hash, size, modified} of the copy
// that this function last wrote, and `from`, the size and date of its source.
// A copy that no longer matches was changed on the iCloud side, so its text
// exists nowhere else and is never overwritten or deleted.
function runMirror() {
  const count = { files: 0, copied: 0, unchanged: 0, removed: 0, waiting: 0, errors: 0, conflicts: 0, archived: 0 };
  const attempt = fn => {
    try { fn(); } catch (e) { count.errors++; print('icloud mirror: ERROR ' + describe(e)); }
  };
  const last = readJson(CLOUD_FILE), before = (last && last.files) || {}, after = {};
  const from = readTree(NOTES), to = readTree(CLOUD_NOTES), folders = new Set();

  // A conflict copy that the iPhone app resolved is in the archive in iCloud.
  // Retire the source too; otherwise it would be mirrored again. A copy that
  // is merely missing is not enough: it is copied again.
  const resolved = new Set();
  for (const dir of fs.list(ICLOUD + ARCHIVE)) for (const n of fs.list(ICLOUD + ARCHIVE + '/' + dir)) resolved.add(pathKey(placeholderFor(n) || n));
  for (const [key, f] of from.files) {
    if (!f.regular || !before[key] || to.files.has(key) || !core.isConflictName(baseName(key)) || !resolved.has(baseName(key))) continue;
    attempt(() => {
      archive(ROOT, NOTES + f.path);
      from.files.delete(key);
      pruneFolders(f.path.slice(1));
      count.archived++;
    });
  }

  for (const [key, f] of from.files) {
    if (!f.regular) { from.files.delete(key); continue; }
    for (let d = key.lastIndexOf('/'); d > 0; d = key.lastIndexOf('/', d - 1)) folders.add(key.slice(0, d));
  }
  count.files = from.files.size;

  // The hash of a copy, or null if it must be downloaded first.
  const cloudHash = (f, known) => {
    const path = CLOUD_NOTES + f.path;
    if (!notDownloaded(path)) return fingerprint(path);
    if (known && f.size === known.size && near(f.modified, known.modified)) return known.hash;
    requestDownload(path);
    return null;
  };

  for (const [key, f] of to.files) if (!from.files.has(key) || (!f.regular && f.waiting === null)) attempt(() => {
    const path = CLOUD_NOTES + f.path, known = before[key], conflict = core.isConflictName(baseName(key));
    const drop = (counter, fn) => { fn(); to.files.delete(key); delete after[key]; count[counter]++; };
    if (known) after[key] = known;
    if (f.waiting === null && !f.regular) return drop('removed', () => fs.remove(path)); // a link: no text of its own
    // Not made by the mirror: an iCloud-side conflict copy stays until someone
    // resolves it. Any other stray file goes to the archive.
    if (!known) return conflict ? undefined : drop('archived', () => archive(ICLOUD, path));
    if (f.waiting !== null) return drop('archived', () => archive(ICLOUD, path)); // cannot be checked for edits
    const hash = cloudHash(f, known);
    if (hash === null) { count.waiting++; return; }
    if (hash !== known.hash) {
      if (conflict) delete after[key]; // now the only copy of this text: leave it
      else drop('conflicts', () => keepCloudVersion(path));
    } else if (conflict) drop('archived', () => archive(ICLOUD, path));
    else drop('removed', () => fs.remove(path));
  });
  for (const [key, path] of [...to.dirs].sort((a, b) => b[0].length - a[0].length)) if (!folders.has(key)) attempt(() => {
    fs.remove(CLOUD_NOTES + path + '/.DS_Store');
    $.rmdir(CLOUD_NOTES + path); // fails harmlessly if something else is in it
  });

  for (const [key, f] of from.files) attempt(() => {
    const old = to.files.get(key), path = CLOUD_NOTES + f.path, known = before[key];
    const record = (hash, copy) => { after[key] = { hash, size: copy.size, modified: copy.modified, from: [f.size, f.modified] }; };
    if (known) after[key] = known;
    if (old && old.waiting !== null) { requestDownload(CLOUD_NOTES + old.waiting); count.waiting++; return; }
    if (old && known && known.from[0] === f.size && known.from[1] === f.modified &&
        old.size === known.size && near(old.modified, known.modified)) { count.unchanged++; return; }
    const data = $.NSData.dataWithContentsOfFile($(NOTES + f.path));
    if (data.isNil()) throw fail('cannot read an exported file');
    const hash = core.sha1(ObjC.unwrap(data.base64EncodedStringWithOptions(0)));
    if (old) {
      if (old.size === f.size && near(old.modified, f.modified)) { record(hash, old); count.unchanged++; return; }
      const current = cloudHash(old, known);
      if (current === null) { count.waiting++; return; }
      if (current === hash) { record(hash, old); count.unchanged++; return; }
      if (!known || current !== known.hash) { keepCloudVersion(CLOUD_NOTES + old.path); count.conflicts++; }
    }
    fs.mkdir(path.slice(0, path.lastIndexOf('/')));
    const put = target => {
      const date = $.NSDate.dateWithTimeIntervalSince1970(f.modified / 1000);
      if (!data.writeToFileAtomically($(target), true)) throw fail('cannot write a file');
      if (!fm.setAttributesOfItemAtPathError($({ NSFileModificationDate: date }), $(target), null)) throw fail('cannot set a file date');
    };
    // The temp file stays out of iCloud. Renaming fails if .state is on another volume.
    const tmp = STATE + '/icloud.tmp';
    put(tmp);
    if ($.rename(tmp, path) !== 0) { fs.remove(tmp); put(path); }
    record(hash, fs.info(path) || f);
    count.copied++;
  });

  fs.write(CLOUD_FILE, JSON.stringify({ at: new Date().toISOString(), count, files: after }));
  print('icloud mirror: ' + Object.keys(count).map(k => k + '=' + count[k]).join(' '));
  return count.errors ? 1 : 0;
}

// ---------- import ----------

const LOCAL = { label: 'import', inbox: INBOX, salt: [], cloud: false };
const CLOUD = { label: 'icloud import', inbox: CLOUD_INBOX, salt: ['icloud'], cloud: true };

// Real names of the files to import, including those not downloaded yet.
function inboxNames(source) {
  const names = fs.list(source.inbox).map(n => (source.cloud && placeholderFor(n)) || n);
  return [...new Set(names)].filter(core.isInboxName).sort();
}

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

function runImport(source) {
  const count = { created: 0, appended: 0, waiting: 0, errors: 0, conflicts: 0 };
  const names = inboxNames(source), done = source.inbox + '/.done';
  if (names.length) {
    const state = loadState(), ledger = readJson(LEDGER_FILE) || {};
    for (const name of names) {
      const path = source.inbox + '/' + name;
      try {
        const info = fs.info(path);
        if (source.cloud && (!info || (info.regular && notDownloaded(path)))) { requestDownload(path); count.waiting++; continue; }
        if (!info || !info.regular) continue;
        if (Math.abs(Date.now() - info.modified) < 5000) { count.waiting++; continue; }
        // The ledger prevents a second import if only the move to .done failed.
        const key = core.sha1(source.salt.concat(name.normalize('NFC'), info.modified, info.size).join('\n'));
        if (!ledger[key]) {
          const text = fs.read(path);
          if (text === null) throw fail('inbox file is not readable UTF-8 text');
          const header = core.splitHeader(text);
          if (!header.content.trim()) { count.waiting++; continue; }
          // A conflict copy is another version of a file, not an addition to
          // the note in its name, so it always becomes a note of its own.
          const conflict = core.isConflictName(name);
          const target = conflict ? null : findTarget(state, name, header);
          if (target && canAppend(target)) {
            gateway().append(target, core.textToHtml(header.content, false));
            count.appended++;
          } else {
            gateway().create(INBOX_FOLDER, core.textToHtml(header.content, true, conflict ? CONFLICT_MARK : ''));
            count.created++;
            if (conflict) count.conflicts++;
          }
          ledger[key] = 1;
          fs.write(LEDGER_FILE, JSON.stringify(ledger));
        }
        const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 17);
        let dest = done + '/' + stamp + '-' + name;
        for (let n = 1; fs.exists(dest); n++) dest = done + '/' + stamp + '-' + n + '-' + name;
        fs.rename(path, dest);
        delete ledger[key];
        fs.write(LEDGER_FILE, JSON.stringify(ledger));
      } catch (e) {
        if (isFatal(e)) throw e;
        count.errors++;
        print(source.label + ': ERROR file#' + core.idHash(name) + ' ' + describe(e));
      }
    }
  }
  print(source.label + ': ' + Object.keys(count).map(k => k + '=' + count[k]).join(' '));
  return count.errors ? 1 : 0;
}

// ---------- status ----------

// Counts conflict copies below a folder, including those not downloaded yet.
const conflictsIn = root => (ObjC.deepUnwrap(fm.subpathsAtPath($(root))) || []).map(baseName)
  .map(n => placeholderFor(n) || n).filter(n => !n.startsWith('.') && !n.startsWith('~syncthing~') && core.isConflictName(n)).length;
const archivedIn = root => fs.list(root + ARCHIVE).reduce((sum, d) => sum + fs.list(root + ARCHIVE + '/' + d).filter(n => n !== '.DS_Store').length, 0);

function runStatus() {
  const s = readJson(STATE_FILE), last = s && s.last;
  const lines = {
    'exported notes': s && s.notes ? Object.keys(s.notes).length : 0,
    'locked notes skipped': last ? last.count.locked : 0,
    'errors in last export': last ? last.count.errors : 0,
    'inbox pending': fs.list(INBOX).filter(core.isInboxName).length,
    'inbox done': fs.list(DONE).filter(n => !n.startsWith('.')).length,
    'conflicts in notes': conflictsIn(NOTES),
    'conflicts in inbox': fs.list(INBOX).filter(n => core.isInboxName(n) && core.isConflictName(n)).length,
    'conflicts archived': archivedIn(ROOT),
    'last finished export': last ? last.at : 'never',
    'icloud folder': ICLOUD === '' ? 'off' : cloudAvailable() ? 'on' : 'not found'
  };
  if (cloudAvailable()) {
    const mirror = readJson(CLOUD_FILE);
    Object.assign(lines, {
      'icloud mirrored files': mirror ? mirror.count.copied + mirror.count.unchanged : 0,
      'icloud waiting for download': mirror ? mirror.count.waiting : 0,
      'icloud mirror errors': mirror ? mirror.count.errors : 0,
      'icloud inbox pending': inboxNames(CLOUD).length,
      'icloud inbox done': fs.list(CLOUD_INBOX + '/.done').filter(n => !n.startsWith('.')).length,
      'icloud conflicts in notes': conflictsIn(CLOUD_NOTES),
      'icloud conflicts in inbox': inboxNames(CLOUD).filter(core.isConflictName).length,
      'icloud conflicts archived': archivedIn(ICLOUD),
      'last icloud mirror': mirror ? mirror.at : 'never'
    });
  }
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
  const cloudStep = (name, fn) => {
    try { code = Math.max(code, fn()); return true; } catch (e) {
      print(name + ': ERROR ' + describe(e));
      code = Math.max(code, errorNumber(e) === -1743 ? 3 : isFatal(e) ? 2 : 1);
      return false;
    }
  };
  if (argv[0] === 'status') step('status', runStatus);
  else {
    const ready = step('setup', () => { [NOTES, DONE, STATE].forEach(fs.mkdir); return 0; });
    const cmd = argv[0], wanted = name => cmd === name || cmd === 'run';
    const exported = ready && wanted('export') && step('export', runExport);
    const imported = ready && (cmd === 'import' || (cmd === 'run' && exported)) && step('import', () => runImport(LOCAL));
    // iCloud comes last, so that a slow or broken iCloud Drive cannot hold up
    // the Syncthing folder.
    if ((exported || imported) && cloudAvailable()) {
      const cloudReady = cloudStep('icloud', () => { setupCloud(); return 0; });
      if (cloudReady && exported) cloudStep('icloud mirror', runMirror);
      if (cloudReady && imported) cloudStep('icloud import', () => runImport(CLOUD));
    }
  }
  $.exit(code);
}
