import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {readFile, mkdtemp, rm} from 'node:fs/promises';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {promisify} from 'node:util';
import {serve} from './worker.mjs';

const exec = promisify(execFile);
const fixtures = new Map();
// Warm actual public release resources before Chrome starts its virtual clock.
async function publicFetch(url, options) {
  if (!fixtures.has(url)) {
    const response = await fetch(url, options);
    if (response.ok) fixtures.set(url, {bytes: await response.arrayBuffer(), headers: response.headers});
    else return response;
  }
  const {bytes, headers} = fixtures.get(url);
  return new Response(bytes, {headers});
}
const env = {ASSETS: {async fetch(request) {
  const name = new URL(request.url).pathname.slice(1);
  const type = {'scores.js': 'text/javascript', 'scores.css': 'text/css', 'scores.html': 'text/html'}[name];
  assert.ok(type);
  return new Response(await readFile(new URL('./public/' + name, import.meta.url)), {headers: {'Content-Type': type}});
}}};
let origin;
const server = createServer(async (req, res) => {
  try {
    const response = await serve(new Request(new URL(req.url, origin)), env, publicFetch, null);
    res.writeHead(response.status, Object.fromEntries(response.headers));
    res.end(Buffer.from(await response.arrayBuffer()));
  } catch { res.writeHead(500).end(); }
});
await new Promise((resolve, reject) => server.on('error', reject).listen(0, '127.0.0.1', resolve));
origin = 'http://127.0.0.1:' + server.address().port;
const profile = await mkdtemp(join(tmpdir(), 'ice-web-chrome-'));

async function render(path) {
  const {stdout} = await exec('google-chrome', [
    '--headless', '--disable-gpu', '--no-sandbox', '--disable-dev-shm-usage',
    '--disable-background-networking', '--host-resolver-rules=MAP gamesheetstats.com ~NOTFOUND',
    '--user-data-dir=' + profile, '--dump-dom', '--virtual-time-budget=8000', origin + path,
  ], {timeout: 35000, maxBuffer: 8 * 1024 * 1024});
  return stdout;
}
try {
  const version = await fetch(origin + '/version.json');
  assert.equal(version.status, 200);
  const {tag} = await version.json();
  for (const path of ['/', '/scores', '/r/' + tag + '/app.js', '/r/' + tag + '/style.css',
    '/r/' + tag + '/mascot.png', '/r/' + tag + '/catalog.js']) {
    const response = await fetch(origin + path);
    assert.equal(response.status, 200, path);
    await response.arrayBuffer();
  }
  const directory = await fetch(origin + '/r/' + tag + '/teams.json');
  const {events} = await directory.json();
  const event = events.find(item => item.teams?.some(team => Number.isSafeInteger(team.id)));
  const team = event.teams.find(team => Number.isSafeInteger(team.id));
  const guide = await render('/');
  assert.match(guide, /id="summary">[\d,.\s]+ venues · [\d,.\s]+ surfaces</);
  assert.match(guide, /class="fav"/);
  const scores = await render('/scores?season=' + event.id + '&team=' + team.id);
  const widget = new URL('https://gamesheetstats.com/seasons/' + event.id + '/games');
  widget.searchParams.set('filter[team]', team.id);
  assert.ok(scores.includes('src="' + widget.href + '"'), 'Scores must open the selected GameSheet registration');
  console.log('PASS Chrome rendered the ' + tag + ' venue catalog and selected team widget.');
} finally {
  server.closeAllConnections();
  server.close();
  await rm(profile, {recursive: true, force: true});
}
