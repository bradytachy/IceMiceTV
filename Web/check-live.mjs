import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {mkdtemp, rm} from 'node:fs/promises';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {promisify} from 'node:util';
import {serve} from './worker.mjs';
import {env} from './test-assets.mjs';
import {checkSite} from './check-production.mjs';

const exec = promisify(execFile);
const fixtures = new Map();
// Warm actual public release resources before Chrome starts its virtual clock.
async function publicFetch(url, options) {
  if (process.argv.includes('--offline')) throw Error('Release service offline');
  if (!fixtures.has(url)) {
    const response = await fetch(url, options);
    if (response.ok) fixtures.set(url, {bytes: await response.arrayBuffer(), headers: response.headers});
    else return response;
  }
  const {bytes, headers} = fixtures.get(url);
  return new Response(bytes, {headers});
}
const production = process.argv.includes('--production');
let origin = 'https://icemicetv.bradytachy.com';
// Run click-through checks only in the local test server's disposable browser profile.
function exerciseControls() {
  let attempt = 0;
  const poll = setInterval(() => {
    if (++attempt > 50) { clearInterval(poll); return; }
    if (location.pathname === '/') {
      const venue = document.querySelector('#list details');
      if (!venue) return;
      venue.open = true;
      if (!venue.querySelector('a[href^="/watch?pane=A&surface="]') ||
          !venue.querySelector('a[href^="/watch?pane=B&surface="]')) return;
    } else {
      const board = document.getElementById('rink-board');
      const pane = document.getElementById('pane-A');
      if (!pane?.querySelector('.choose').onclick) return;
      pane.querySelector('.choose').click();
      const search = document.getElementById('rink-search');
      search.value = 'Ice'; search.dispatchEvent(new Event('input'));
      const match = document.querySelector('#rink-options button');
      if (!match) return;
      match.click();
      const layout = document.getElementById('layout');
      layout.value = 'stack'; layout.dispatchEvent(new Event('change'));
      const saved = JSON.parse(localStorage.getItem('icemicetv.web.watch.v1'));
      if (board.dataset.layout !== 'stack' || !saved.A || !saved.B ||
          !pane.querySelector('.player-link').href.endsWith('/'+saved.A+'/live')) return;
    }
    document.body.dataset.controlsPassed = 'yes'; clearInterval(poll);
  }, 60);
}
const server = production ? null : createServer(async (req, res) => {
  try {
    const response = await serve(new Request(new URL(req.url, origin)), env, publicFetch, null);
    res.writeHead(response.status, Object.fromEntries(response.headers));
    const url = new URL(req.url, origin);
    if (url.searchParams.has('test-controls') && ['/', '/watch'].includes(url.pathname)) {
      const code = '<script>(' + exerciseControls.toString() + ')();</script>';
      res.end((await response.text()).replace('</body>', code + '</body>'));
    } else res.end(Buffer.from(await response.arrayBuffer()));
  } catch { res.writeHead(500).end(); }
});
if (server) {
  await new Promise((resolve, reject) => server.on('error', reject).listen(0, '127.0.0.1', resolve));
  origin = 'http://127.0.0.1:' + server.address().port;
}
const profile = await mkdtemp(join(tmpdir(), 'ice-web-chrome-'));

async function render(path) {
  const {stdout} = await exec(process.env.CHROME_BIN || 'google-chrome', [
    '--headless', '--disable-gpu', '--no-sandbox', '--disable-dev-shm-usage',
    '--disable-background-networking', '--host-resolver-rules=MAP gamesheetstats.com ~NOTFOUND',
    '--user-data-dir=' + profile, '--dump-dom', '--virtual-time-budget=8000', origin + path,
  ], {timeout: 35000, maxBuffer: 8 * 1024 * 1024});
  return stdout;
}
try {
  const {tag, venues, competitions, exampleRink} = await checkSite(origin);
  if (production && process.env.EXPECTED_TAG) assert.equal(tag, process.env.EXPECTED_TAG);
  const directory = await fetch(origin + '/r/' + tag + '/teams.json');
  const {events} = await directory.json();
  const event = events.find(item => item.teams?.some(team => Number.isSafeInteger(team.id)));
  const team = event.teams.find(team => Number.isSafeInteger(team.id));
  const guide = await render('/');
  assert.match(guide, /id="summary">[\d,.\s]+ venues · [\d,.\s]+ surfaces</);
  assert.match(guide, /class="fav"/);
  const watch = await render('/watch?pane=B&surface=' + exampleRink.id);
  assert.ok(watch.includes('class="rink-status"') && watch.includes('class="rink-detail"'), 'Watch must render the board');
  assert.ok(watch.includes('https://watch.livebarn.com/en/video/' + exampleRink.id + '/live'), 'Watch must provide the official player');
  if (!production) {
    for (const path of ['/?test-controls', '/watch?test-controls']) {
      assert.match(await render(path), /<body[^>]*data-controls-passed="yes"/, 'Guide/Watch click-through failed at ' + path);
    }
  }
  const home = await render('/scores');
  assert.ok(home.includes('Favorite teams') && home.includes('Add Favorite'), 'Scores must open on favorites');
  const scores = await render('/scores?season=' + event.id + '&team=' + team.id);
  const widget = new URL('https://gamesheetstats.com/seasons/' + event.id + '/games');
  widget.searchParams.set('filter[team]', team.id);
  assert.ok(scores.includes('src="' + widget.href + '"'), 'Scores must open the selected GameSheet registration');
  console.log('PASS Chrome rendered ' + origin + ' (' + tag + '), ' + venues + ' venues, both Watch panes and the selected GameSheet widget from ' + competitions + ' competitions.');
} finally {
  server?.closeAllConnections();
  server?.close();
  await rm(profile, {recursive: true, force: true});
}
