// Replaces lib/gateway.js in tests: "Notes" is the JSON file $FAKE_NOTES.
(function (fail) {
  const path = env('FAKE_NOTES');
  const db = () => JSON.parse(fs.read(path));
  const save = d => fs.write(path, JSON.stringify(d));
  const get = id => {
    const n = db().notes.find(x => x.id === id);
    if (!n) throw Object.assign(new Error('SECRET not found'), { errorNumber: -1728 });
    return n;
  };
  const fetched = env('FAKE_LOG');
  return {
    snapshot() {
      const d = db();
      if (d.hang) $.sleep(60);
      if (d.error) throw Object.assign(new Error('SECRET'), { errorNumber: d.error });
      const by = {};
      d.notes.forEach(n => (by[n.folder] = by[n.folder] || []).push(n.id));
      return {
        ids: d.notes.map(n => n.id), names: d.notes.map(n => n.name), modified: d.notes.map(n => n.modified),
        locked: d.notes.map(n => !!n.locked),
        folders: Object.keys(by).map(f => ({ path: f.split('/'), trash: f.includes('최근 삭제된 항목'), ids: by[f] }))
      };
    },
    isLocked: id => !!get(id).locked,
    body(id) {
      const n = get(id);
      if (n.locked) throw fail('test: read a locked body');
      fs.write(fetched, (fs.read(fetched) || '') + id + '\n');
      return n.body;
    },
    attachmentNames: id => get(id).files || [],
    attachmentCount: id => (get(id).files || []).length,
    append(id, html) { const d = db(); d.notes.find(n => n.id === id).body += html; save(d); },
    create(folder, html) {
      const d = db();
      d.notes.push({ id: 'new' + d.notes.length, name: 'new', folder: 'iCloud/' + folder, modified: 1000, body: html });
      save(d);
    }
  };
})
