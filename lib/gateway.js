// The only file that talks to Apple Notes. Evaluates to a factory.
(function (fail) {
  'use strict';
  const app = Application('Notes');

  const TRASH = ['Recently Deleted', '최근 삭제된 항목', '最近删除', '最近刪除', '最近削除した項目',
    'Zuletzt gelöscht', 'Supprimés récemment', 'Suppressions récentes', 'Eliminado', 'Eliminados', 'Eliminati di recente'];

  // One Apple Event for all folders when Notes returns one list per folder;
  // otherwise one event per folder.
  function perFolder(ids, bulk, single) {
    if (!ids.length) return [];
    try {
      const r = bulk();
      if (Array.isArray(r) && r.length === ids.length && r.every(Array.isArray)) return r;
    } catch (e) { /* fall through; a real failure repeats below */ }
    return ids.map(id => single(app.folders.byId(id)));
  }

  function readFolders() {
    const result = [];
    const accountIds = app.accounts.id(), accountNames = app.accounts.name();
    accountIds.forEach((accountId, a) => {
      const all = app.accounts.byId(accountId).folders;
      const known = new Map();
      let ids = all.id(), names = all.name();
      let kids = perFolder(ids, () => all.folders.id(), f => f.folders.id());
      let kidNames = perFolder(ids, () => all.folders.name(), f => f.folders.name());
      let notes = perFolder(ids, () => all.notes.id(), f => f.notes.id());
      // account.folders may or may not list nested folders, so handle both.
      while (ids.length) {
        const nextIds = [], nextNames = [];
        ids.forEach((id, i) => known.set(id, { name: names[i], kids: kids[i], notes: notes[i], parent: null }));
        ids.forEach((id, i) => kids[i].forEach((kid, k) => {
          if (!known.has(kid) && !nextIds.includes(kid)) { nextIds.push(kid); nextNames.push(kidNames[i][k]); }
        }));
        ids = nextIds; names = nextNames;
        const refs = ids.map(id => app.folders.byId(id));
        kids = refs.map(f => f.folders.id());
        kidNames = refs.map(f => f.folders.name());
        notes = refs.map(f => f.notes.id());
      }
      known.forEach((f, id) => f.kids.forEach(kid => { if (known.has(kid)) known.get(kid).parent = id; }));
      known.forEach(f => {
        const path = [], seen = new Set();
        for (let p = f; p && !seen.has(p); p = known.get(p.parent)) { seen.add(p); path.unshift(p.name); }
        result.push({ path: [accountNames[a]].concat(path), trash: path.some(n => TRASH.includes(n.normalize('NFC'))), ids: f.notes });
      });
    });
    return result;
  }

  return {
    // Each property is a separate bulk event, so confirm that the list did not
    // change in between; otherwise values could belong to different notes.
    snapshot() {
      for (let attempt = 0; attempt < 3; attempt++) {
        const all = app.notes;
        const ids = all.id();
        if (!ids.length) return { ids, names: [], modified: [], locked: [], folders: [] };
        const names = all.name(), dates = all.modificationDate(), locked = all.passwordProtected();
        const folders = readFolders();
        const again = all.id();
        if ([names, dates, locked, again].every(l => l.length === ids.length) && again.every((id, i) => id === ids[i])) {
          return { ids, names, modified: dates.map(d => d.getTime()), locked, folders };
        }
      }
      throw fail('notes kept changing while being listed; will retry on the next run');
    },
    isLocked: id => app.notes.byId(id).passwordProtected(),
    body: id => app.notes.byId(id).body(),
    attachmentNames: id => app.notes.byId(id).attachments.name(),
    attachmentCount: id => app.notes.byId(id).attachments.id().length,
    append(id, html) {
      const note = app.notes.byId(id);
      note.body = note.body() + '\n' + html;
    },
    create(folderName, html) {
      const account = app.defaultAccount();
      const names = account.folders.name();
      const at = names.findIndex(n => n.normalize('NFC') === folderName);
      const folder = at >= 0 ? account.folders.byId(account.folders.id()[at])
        : app.make({ new: 'folder', at: account, withProperties: { name: folderName } });
      app.make({ new: 'note', at: folder, withProperties: { body: html } });
    }
  };
})
