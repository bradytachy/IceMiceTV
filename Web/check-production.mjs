import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';

export async function checkSite(origin, read = fetch) {
  async function get(path, type) {
    const response = await read(new URL(path, origin), {signal: AbortSignal.timeout(15000), cache: 'no-store'});
    assert.equal(response.status, 200, path + ' returned HTTP ' + response.status);
    assert.match(response.headers.get('content-type') || '', type, path + ' returned the wrong content type');
    return response;
  }
  const root = await get('/', /text\/html/);
  const tag = root.headers.get('X-IceMiceTV-Release');
  assert.match(tag || '', /^v\d+\.\d+\.\d+$/, 'Homepage release tag missing');
  assert.ok(root.headers.has('X-IceMiceTV-Bundled-Release'), 'Waiting for the Worker with a bundled guide');
  const base = '/r/' + tag + '/';
  const html = await root.text();
  assert.ok(html.includes('<base href="' + base + '">') && html.includes('id="query"'), 'Venue guide missing');
  const repo = 'https://github.com/bradytachy/IceMiceTV/releases/';
  const download = repo + 'download/' + tag + '/IceMiceTV-' + tag.slice(1) + '-macOS.zip';
  assert.ok(html.includes(download), 'Mac link does not match the guide');
  const info = await (await get('/version.json', /json/)).json();
  assert.deepEqual(info, {tag, release: repo + 'tag/' + tag});
  const watch = await (await get('/watch', /text\/html/)).text();
  for (const [tab, path] of [['Guide','/'],['Watch','/watch'],['Scores','/scores']]) {
    const route = 'href="' + path + '"';
    assert.ok(html.includes(route) && watch.includes(route), tab + ' tab missing');
  }
  assert.ok(watch.includes('id="pane-A"') && watch.includes('id="pane-B"') && watch.includes('id="layout"') &&
    watch.includes(base + 'catalog.js'), 'Watch board or its catalog missing');
  const scores = await (await get('/scores', /text\/html/)).text();
  assert.ok(scores.includes('data-directory="' + base + 'teams.json"') && scores.includes('id="team-search"') &&
    scores.includes(download) && scores.includes('id="find"') && scores.includes('id="add"'), 'Scores page or pinned team directory missing');
  const [catalog, directory, mascot] = await Promise.all([
    get(base + 'catalog.js', /javascript/).then(r => r.text()),
    get(base + 'teams.json', /json/).then(r => r.json()),
    get(base + 'mascot.png', /^image\/png/).then(r => r.arrayBuffer()),
  ]);
  const assignment = catalog.trim().match(/^(?:const|let|var)\s+catalog\s*=\s*(\{[\s\S]*\})\s*;?$/);
  assert.ok(assignment, 'Invalid venue catalog script');
  const {venues} = JSON.parse(assignment[1]);
  assert.ok(venues?.some(v => v.name && v.surfaces?.length), 'Venue directory is empty');
  assert.ok(directory.events?.some(e => e.teams?.some(t => t.name && t.id)), 'Team directory is empty');
  assert.deepEqual([...new Uint8Array(mascot).slice(0, 8)], [137, 80, 78, 71, 13, 10, 26, 10]);
  for (const [path, type] of [[base + 'app.js', /javascript/], [base + 'style.css', /css/],
    ['/scores.js', /javascript/], ['/scores.css', /css/], ['/watch.js', /javascript/], ['/guide-watch.js', /javascript/], ['/shell.css', /css/],
    ...(watch.includes('/rink-resolver.js') ? [['/rink-resolver.js', /javascript/]] : [])]) {
    const body = await (await get(path, type)).text();
    assert.ok(body.trim().length > 0 && !body.trimStart().startsWith('<'), path + ' has no usable asset');
  }
  const venue = venues.find(v => v.name && v.surfaces?.some(s => Number.isSafeInteger(s.id)));
  return {tag, venues: venues.length, competitions: directory.events.length,
    exampleRink: {name: venue.name, id: venue.surfaces.find(s => Number.isSafeInteger(s.id)).id}};

}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const origin = process.argv[2] || 'https://icemicetv.bradytachy.com';
  try {
    const {tag, venues, competitions} = await checkSite(origin);
    if (process.env.EXPECTED_TAG) assert.equal(tag, process.env.EXPECTED_TAG, 'Unexpected active release tag');
    console.log('Verified ' + origin + ' with IceMiceTV ' + tag + ', ' + venues + ' venues and ' +
      competitions + ' competitions. Guide, Scores and their browser assets passed.');
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
