// Unit tests for lib/core.js. Does not touch Notes.
ObjC.import('Foundation');
ObjC.import('stdlib');
function run(argv) {
  const root = argv[0];
  const read = p => ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError($(root + '/' + p), 4, null));
  const core = (0, eval)(read('lib/core.js'));
  let failed = 0, passed = 0;
  const eq = (name, got, want) => {
    if (got === want) { passed++; return; }
    failed++;
    console.log('FAIL ' + name + '\n--- got\n' + got + '\n--- want\n' + want);
  };
  for (const f of ['basic', 'lists', 'table-code', 'attachments']) {
    eq('fixture ' + f, core.htmlToMarkdown(read('test/fixtures/' + f + '.html')) + '\n', read('test/fixtures/' + f + '.md'));
  }
  eq('sha1', core.sha1('abc'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
  eq('sha1 long utf8', core.sha1('한'.repeat(100)), argv[1]);
  eq('empty', core.htmlToMarkdown(''), '');
  eq('attachment names', core.htmlToMarkdown('<div>x</div><img src="data:image/png;base64,AA">', ['a.png', '보고서.pdf', null]),
    'x\n\n[attachment: image/png]\n\n[attachment: 보고서.pdf]'.replace('x\n\n', 'x  \n'));
  eq('escaped html stays text', core.htmlToMarkdown('<div>&lt;b&gt;x&lt;/b&gt; &amp;lt;</div>'), '\\<b>x\\</b> \\&lt;');
  eq('unclosed tags', core.htmlToMarkdown('<ul><li>a<li>b</ul><div><b>x'), '- a\n- b\n\n**x**');
  eq('sanitize', core.sanitize('  a/b\\c:d*e?"<>|\n한글 中文. '), 'abcde 한글 中文');
  eq('sanitize dots', core.sanitize('../..'), 'Untitled');
  eq('sanitize NFC', core.sanitize('한글'.normalize('NFD')), '한글');
  eq('sanitize length', String([...core.sanitize('a'.repeat(200))].length), '80');
  eq('sanitize bytes', String([...core.sanitize('가'.repeat(200))].length), '66');
  eq('sanitize emoji', String([...core.sanitize('😀'.repeat(200))].length), '50');
  eq('hash name', core.hashFromName('제목-0a1b2c3d.md'), '0a1b2c3d');
  eq('hash none', String(core.hashFromName('제목-0a1b2c3.md')), 'null');
  eq('conflict name', core.conflictName('회의-0a1b2c3d.md', '20270101-101010', 'icloud'), '회의-0a1b2c3d.sync-conflict-20270101-101010-icloud.md');
  eq('conflict of a conflict', core.conflictName('a.sync-conflict-20260101-000000-ABCDEFG.md', '20270101-101010', 'icloud'), 'a.sync-conflict-20270101-101010-icloud.md');
  eq('title that looks like a conflict', String(core.isConflictName(core.notePath(['x'], 'a.sync-conflict-b', 'n1'))), 'false');
  eq('conflict title', core.textToHtml('# 회의\n본문', true, ' (충돌 사본)'), '<div><h1>회의 (충돌 사본)</h1></div>\n<div>본문</div>');
  eq('inbox names', ['a.md', 'b.TXT', '.h.md', '.syncthing.a.md.tmp', 'c.pdf', '~syncthing~x.md'].filter(core.isInboxName).join(), 'a.md,b.TXT');
  const file = core.renderFile({ title: 'a"b', folders: ['iCloud', 'x'], modified: 0, id: 'x-coredata://1/p1', html: '<div>hi</div>', attachments: [] });
  eq('header round trip', core.splitHeader(file).id + core.splitHeader(file).content, 'x-coredata://1/p1\nhi\n');
  eq('comment header', core.splitHeader('<!-- note_id: x://p1 -->\nhi').id, 'x://p1');
  eq('other front matter', String(core.splitHeader('---\ntags: x\n---\nhi').id), 'null');
  eq('import html', core.textToHtml('\n# 제목 <1>\r\n'.replace('\r', '') + '\n  a & b\n', true),
    '<div><h1>제목 &lt;1&gt;</h1></div>\n<div><br></div>\n<div>&nbsp;&nbsp;a &amp; b</div>');
  eq('marks', core.htmlToMarkdown('<div><b>a <i>b</i></b> c <i><b>d</b> e</i><b> </b>f</div>'), '**a *b*** c **_d_** *e* f');

  // lib/gateway.js against a mock Notes: account > A > B, plus a trash folder.
  const gatewayWith = (flat, nestedLists, unstable) => {
    const tree = { A: { kids: ['B'], notes: ['n1'] }, B: { kids: [], notes: ['n2'] }, T: { kids: [], notes: ['n3'] } };
    const name = { A: '메모', B: '하위', T: '최근 삭제된 항목' };
    const list = ids => ({
      id: () => ids, name: () => ids.map(i => name[i]),
      folders: { id: () => (nestedLists ? ids.map(i => tree[i].kids) : [].concat(...ids.map(i => tree[i].kids))),
        name: () => (nestedLists ? ids.map(i => tree[i].kids.map(k => name[k])) : []) },
      notes: { id: () => (nestedLists ? ids.map(i => tree[i].notes) : [].concat(...ids.map(i => tree[i].notes))) }
    });
    let calls = 0;
    const app = {
      accounts: { id: () => ['acc'], name: () => ['iCloud'], byId: () => ({ folders: list(flat ? ['A', 'B', 'T'] : ['A', 'T']) }) },
      folders: { byId: i => ({ folders: list(tree[i].kids), notes: { id: () => tree[i].notes } }) },
      notes: {
        id: () => (unstable && calls++ % 2 ? ['n2', 'n1', 'n3'] : ['n1', 'n2', 'n3']), name: () => ['1', '2', '3'],
        modificationDate: () => [1, 2, 3].map(x => new Date(x)), passwordProtected: () => [false, false, true]
      }
    };
    return new Function('Application', 'return (' + read('lib/gateway.js') + ')')(() => app)(m => new Error(m));
  };
  const want = 'iCloud/메모/하위=n2 iCloud/메모=n1 iCloud/최근 삭제된 항목=n3!';
  for (const flat of [true, false]) for (const nested of [true, false]) {
    const got = gatewayWith(flat, nested).snapshot().folders.map(f => f.path.join('/') + '=' + f.ids + (f.trash ? '!' : '')).sort().join(' ');
    eq('folder tree flat=' + flat + ' nested=' + nested, got, want);
  }
  let refused = false;
  try { gatewayWith(true, true, true).snapshot(); } catch (e) { refused = true; }
  eq('unstable list refused', String(refused), 'true');

  const big = '<div><img src="data:image/jpeg;base64,' + 'A'.repeat(8e6) + '"></div>' + '<div>line <b>x</b></div>'.repeat(5000);
  const t = Date.now();
  core.htmlToMarkdown(big);
  const ms = Date.now() - t;
  eq('8 MB note under 5 s', String(ms < 5000), 'true');
  console.log('unit: ' + passed + ' passed, ' + failed + ' failed (large note ' + ms + ' ms)');
  $.exit(failed ? 1 : 0);
}
