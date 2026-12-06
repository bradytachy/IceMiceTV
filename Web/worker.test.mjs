import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {serve} from './worker.mjs';
import {env} from './test-assets.mjs';
import {checkSite} from './check-production.mjs';

const site = 'https://icemicetv.bradytachy.com';
const source = 'https://raw.githubusercontent.com/bradytachy/IceMiceTV/refs/tags/';
const latest = 'https://api.github.com/repos/bradytachy/IceMiceTV/releases/latest';
const guide = await readFile(new URL('../Resources/web/index.html', import.meta.url), 'utf8');
function release(tag) {
  const file = 'IceMiceTV-' + tag.slice(1) + '-macOS.zip';
  return {tag_name: tag, published_at: '2026-12-05T23:17:54Z', draft: false, prerelease: false,
    assets: [file, file + '.sha256'].map(name => ({name, state: 'uploaded'}))};
}
function upstream(info) {
  return async url => {
    if (url === latest) return Response.json(info);
    if (url.startsWith(source) && url.endsWith('/web/index.html')) return new Response(guide);
    if (url.startsWith(source)) return new Response('release asset');
    return new Response('missing', {status: 404});
  };
}
const request = (path, method = 'GET') => new Request(site + path, {method});

test('venue guide pins relative assets and the Mac download to one published version', async () => {
  for (const version of ['1.6.0', '1.11.2']) {
    const tag = 'v' + version;
    const response = await serve(request('/'), env, upstream(release(tag)), null);
    const html = await response.text();
    assert.equal(response.headers.get('X-IceMiceTV-Release'), tag);
    assert.ok(html.includes('<base href="/r/' + tag + '/">'));
    assert.ok(html.includes('/releases/download/' + tag + '/IceMiceTV-' + version + '-macOS.zip'));
    assert.match(html, /href="\/scores"/);
    assert.match(html, /id="query"/);
    assert.match(html, /src="app.js"/);
  }
});

test('published v1.6.0 uses its actual tagged Guide assets with the approved Worker interface', async () => {
  const tag = 'v1.6.0';
  // SHA-256 of the immutable Git tag, not of the moving main-branch catalog.
  const expected = {
    'guide.txt':'9762d3a82d93d9ed3207fbd0de2a016a16b17f2a07ecd3d9899b0c964671c56f',
    'app.js':'40d9929c56d09a744835201e49c336dbba4d5cb6e5acff5aac26ee8737e81c9a',
    'catalog.js':'4328cc5dc4e581e1f4570478a0942b2697e38b7e3a4f33b8f8bbcfae166892e0',
    'mascot.png':'8e219d53d399d9a85dc2c48f4006fc7f7c59e8ed9c8ece84a491a4ddc502c173',
    'scores-results.js':'9ef1d4267ec0dc003f5cb3c033ed2bf13729ab9d9604e7e883c8804af7df5b7e',
    'style.css':'91e9269e80ab6ac01fde191a5cca22fab6c5bc8362c5f19a672fbda7633dfecf',
    'teams.json':'8ec51d8063b5fa3c683bb89d2cfb6589785b3396ab0fc0f8fd825baab0cfaaa1',
  };
  const fetchPublic = async url => {
    if (url === latest) return Response.json(release(tag));
    throw Error('Upstream asset unavailable');
  };
  const read = input => serve(new Request(input),env,fetchPublic,null);
  const {tag: servedTag} = await checkSite(site, read);
  assert.equal(servedTag,tag);
  for (const [name, hash] of Object.entries(expected)) {
    const response = name === 'guide.txt' ? await env.ASSETS.fetch(request('/bundled/v1.6.0/guide.txt')) :
      await read(site + '/r/v1.6.0/' + name);
    assert.equal(response.status,200,name);
    assert.equal(createHash('sha256').update(Buffer.from(await response.arrayBuffer())).digest('hex'),hash,name);
  }
  const fallback = await read(site + '/r/v1.5.0/teams.json');
  assert.deepEqual(Buffer.from(await fallback.arrayBuffer()),
    await readFile(new URL('./public/bundled/v1.5.0/teams.json', import.meta.url)));
  const scores = await (await read(site + '/scores?demo=1')).text();
  assert.match(scores,/data-directory="\/r\/v1\.6\.0\/teams\.json"/);
  assert.doesNotMatch(scores,/preview-seeded|Preview Harbor|Local demo/);
  const script = await (await read(site + '/scores.js')).text();
  assert.match(script,/Show score ticker/);
  assert.equal((await read(site + '/preview.mjs')).status,404);
  assert.equal((await read(site + '/api/team/81001/91001?demo=1')).status,503);
});

test('incomplete releases, drafts and prereleases never become the active release', async () => {
  const r = release('v2.0.0');
  for (const info of [{...r, prerelease: true}, {...r, draft: true}, {...r, published_at: null},
    {...r, tag_name: 'main'}, {...r, assets: r.assets.slice(0, 1)}]) {
    const response = await serve(request('/version.json'), env, upstream(info), null);
    assert.equal((await response.json()).tag, 'v1.6.0');
  }
  const result = await serve(request('/version.json'), env, upstream(r), null);
  assert.deepEqual(await result.json(), {tag: 'v2.0.0', release: 'https://github.com/bradytachy/IceMiceTV/releases/tag/v2.0.0'});
});

test('cached discovery retains the last good release on an outage and advances on recovery', async () => {
  const entries = new Map();
  const cache = {async match(key) { return entries.get(key)?.clone(); }, async put(key, value) { entries.set(key, value); }};
  const key = site + '/_cache/verified-web-release-v2';
  const expire = async () => entries.set(key, Response.json({...await entries.get(key).clone().json(), checkedAt:0}));
  const current = async (fetch) => (await (await serve(request('/version.json'), env, fetch, cache)).json()).tag;
  entries.set(key, Response.json({tag:'v1.5.0',checkedAt:Date.now(),guide}));
  assert.equal(await current(upstream(release('v1.5.0'))), 'v1.6.0');
  await expire();
  assert.equal(await current(async () => new Response(null,{status:429})), 'v1.6.0');
  await expire();
  assert.equal(await current(upstream({...release('v1.7.0'), assets: []})), 'v1.6.0');
  await expire();
  assert.equal(await current(upstream(release('v1.10.0'))), 'v1.10.0');
  await expire();
  assert.equal(await current(upstream(release('v1.9.0'))), 'v1.10.0');
  await expire();
  assert.equal(await current(() => { throw Error(); }), 'v1.10.0');
});

test('release asset allowlist, browser-only controls and HEAD requests', async () => {
  const fetched = [];
  const mock = async url => { fetched.push(url); return new Response('fixture'); };
  const result = await serve(request('/r/v1.7.1/catalog.js'), env, mock, null);
  assert.match(result.headers.get('Content-Type'), /javascript/);
  assert.deepEqual(fetched, [source + 'v1.7.1/Resources/data/catalog.js']);
  assert.deepEqual(await (await serve(request('/viewer.json'), env, mock, null)).json(), {mac: false});
  assert.equal(await (await serve(request('/r/v1.5.0/style.css', 'HEAD'), env, mock, null)).text(), '');
  assert.equal((await serve(request('/r/main/app.js'), env, mock, null)).status, 404);
  assert.equal((await serve(request('/r/v1.5.0/update.py'), env, mock, null)).status, 404);
  const stylesheet = await serve(request('/r/v1.7.1/theme/rink.css'), env, mock, null);
  assert.match(stylesheet.headers.get('Content-Type'), /text\/css/);
  assert.ok(fetched.includes(source + 'v1.7.1/Resources/web/theme/rink.css'));
  assert.equal((await serve(request('/r/v1.5.0/%2e%2e%2fupdate.js'), env, mock, null)).status, 404);
  assert.equal((await serve(request('/screen/1/860', 'POST'), env, mock, null)).status, 405);
});

test('Scores uses the release team directory and a browser-local favorites interface', async () => {
  const response = await serve(request('/scores?season=17096&team=604602'), env, upstream(release('v1.5.0')), null);
  assert.equal(response.status, 200);
  const html = await response.text();
  assert.match(html, /data-directory="\/r\/v1\.6\.0\/teams.json"/);
  assert.match(html, /id="competition-list"/);
  assert.doesNotMatch(html, /__TAG__|<!-- navigation -->/);
  assert.equal((await serve(request('/scores.js'), env, upstream(release('v1.5.0')), null)).status, 200);
});

test('a cold edge serves the full site when GitHub is unavailable', async () => {
  const calls = new Set();
  const offline = async url => { calls.add(url); throw Error('GitHub is unreachable'); };
  const read = url => serve(new Request(url), env, offline, null);
  const result = await checkSite(site, read);
  assert.equal(result.tag, 'v1.6.0');
  assert.ok(result.venues > 0 && result.competitions > 0);
  assert.deepEqual([...calls], [latest], 'Bundled assets must work without GitHub subrequests');
});

test('a release with an inaccessible guide or rink catalog never replaces the working site', async () => {
  for (const path of ['/web/index.html', '/data/catalog.js']) {
    const candidate = upstream(release('v1.7.0'));
    const partial = url => url.endsWith(path) ? new Response('unavailable', {status: 403}) : candidate(url);
    const read = url => serve(new Request(url), env, partial, null);
    assert.equal((await checkSite(site, read)).tag, 'v1.6.0');
  }
});

test('a direct tagged asset fetch exception is isolated from the bundled release', async () => {
  const offline = async () => { throw Error('fetch failed'); };
  assert.equal((await serve(request('/r/v1.7.0/teams.json'),env,offline,null)).status,502);
  assert.equal((await serve(request('/r/v1.6.0/teams.json'),env,offline,null)).status,200);
});

test('a first visitor sees the guide while the Cloudflare background update is pending', async () => {
  let finish;
  const pending = new Promise(resolve => { finish = resolve; });
  const jobs = [];
  const ctx = {waitUntil(task) { jobs.push(task); }};
  const cache = {async match() {}, async put() {}};
  const response = await serve(request('/'), env, () => pending, cache, ctx);
  assert.equal(response.status, 200);
  assert.match(await response.text(), /id="query"/);
  assert.equal(jobs.length, 1);
  finish(new Response(null, {status: 429}));
  await Promise.all(jobs);
});

test('a working version endpoint cannot hide a broken public homepage', async () => {
  const read = url => url.pathname === '/' ? new Response('release unavailable', {status: 503}) :
    serve(new Request(url), env, upstream(release('v1.5.0')), null);
  await assert.rejects(checkSite(site, read), /returned HTTP 503/);
});
