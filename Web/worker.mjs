import {scoreboardAPI} from './scoreboard.mjs';
const repository = 'bradytachy/IceMiceTV';
const github = 'https://github.com/' + repository;
const bundledTag = 'v1.6.0';
const bundledTags = new Set(['v1.5.0', bundledTag]);
const guideAssets = ['catalog.js', 'app.js', 'style.css', 'mascot.png', 'teams.json'];
const bundledAssets = new Set([...guideAssets, 'scores-results.js']);
const tagPattern = /^v\d+\.\d+\.\d+$/;
function compareTags(a, b) {
  const parts = tag => tag.slice(1).split('.').map(BigInt);
  const left = parts(a), right = parts(b);
  for (let i = 0; i < 3; i++) {
    if (left[i] !== right[i]) return left[i] > right[i] ? 1 : -1;
  }
  return 0;
}
const minute = 60_000;
const mediaTypes = new Map([
  ['js', 'text/javascript; charset=utf-8'], ['mjs', 'text/javascript; charset=utf-8'],
  ['css', 'text/css; charset=utf-8'], ['json', 'application/json; charset=utf-8'],
  ['png', 'image/png'], ['webp', 'image/webp'], ['jpeg', 'image/jpeg'], ['jpg', 'image/jpeg'],
  ['svg', 'image/svg+xml'], ['ico', 'image/x-icon'], ['woff', 'font/woff'], ['woff2', 'font/woff2'],
]);
function releaseAsset(name) {
  const type = mediaTypes.get(name.split('.').pop().toLowerCase());
  if (!type) return null;
  if (name === 'catalog.js') return ['data/catalog.js', type];
  if (name === 'teams.json') return ['data/gamesheet-teams.json', type];
  return ['web/' + name, type];
}

function textResponse(body, status = 200, type = 'text/plain; charset=utf-8', extra = {}) {
  return new Response(body, {status, headers: {
    'Content-Type': type, 'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff', ...extra,
  }});
}

function staticFile(origin, env, path) {
  return env.ASSETS.fetch(new Request(new URL(path, origin)));
}

async function latestRelease(origin, fetchPublic, cache, ctx) {
  const key = origin + '/_cache/verified-web-release-v2';
  const fallback = {tag: bundledTag};
  const cached = cache && await cache.match(key).catch(() => undefined);
  const entry = cached && await cached.json().catch(() => undefined);
  const saved = entry && typeof entry.tag === 'string' && tagPattern.test(entry.tag) &&
    compareTags(entry.tag, bundledTag) >= 0 && (entry.tag === bundledTag || entry.guide) ? entry : fallback;
  if (Date.now() - saved.checkedAt < minute) return saved;
  async function refresh() {
    let active;
    try {
      active = await discoverRelease(origin, fetchPublic, cache, saved);
    } catch {
      active = saved;
    }
    const current = {...active, checkedAt: Date.now()};
    if (cache) await cache.put(key, new Response(JSON.stringify(current), {
      headers: {'Cache-Control': 'public, max-age=604800', 'Content-Type': 'application/json'},
    })).catch(() => {});
    return current;
  }
  if (ctx && cache) {
    ctx.waitUntil(refresh());
    return saved;
  }
  return refresh();
}

async function discoverRelease(origin, fetchPublic, cache, saved) {
  const response = await fetchPublic('https://api.github.com/repos/' + repository + '/releases/latest', {
    headers: {'User-Agent': 'IceMiceTV-Web', Accept: 'application/vnd.github+json'},
    signal: AbortSignal.timeout(4000),
    cf: {cacheEverything: true, cacheTtlByStatus: {'200-299': 30, '400-599': 0}},
  });
  if (!response.ok) throw new Error('GitHub release lookup failed');
  const release = await response.json();
  const tag = release.tag_name;
  if (release.draft || release.prerelease || !release.published_at || !tagPattern.test(tag)) {
    throw new Error('No published stable version');
  }
  const zip = 'IceMiceTV-' + tag.slice(1) + '-macOS.zip';
  const files = new Set(release.assets.filter(asset => asset.state === 'uploaded').map(asset => asset.name));
  if (!files.has(zip) || !files.has(zip + '.sha256')) throw new Error('Mac download is incomplete');
  // An older or briefly stale GitHub listing must not downgrade a known release.
  if (compareTags(tag, saved.tag) < 0) return saved;
  let active = {tag};
  if (tag !== bundledTag) {
    if (saved.tag === tag && saved.guide) {
      active = saved;
    } else {
      const template = await taggedFile(tag, 'web/index.html', fetchPublic);
      if (!template.ok) throw new Error('Guide unavailable');
      const guide = await template.text();
      if (!/<head\b/i.test(guide) || !/<body\b/i.test(guide)) throw new Error('Invalid guide');
      const assets = new Set(guideAssets);
      for (const match of guide.matchAll(/(?:src|href)=["']((?:[\w-][\w.-]*\/)*[\w-][\w.-]*\.[\w]+)["']/gi)) {
        if (releaseAsset(match[1])) assets.add(match[1]);
      }
      await Promise.all([...assets].map(async name => {
        const response = await remoteAsset(origin, tag, name, fetchPublic, cache);
        if (!response.ok) throw new Error('Incomplete web assets');
        if (!(await response.arrayBuffer()).byteLength) throw new Error('Empty web asset');
      }));
      active.guide = guide;
    }
  }
  return active;
}

function taggedFile(tag, path, fetchPublic) {
  return fetchPublic('https://raw.githubusercontent.com/' + repository + '/refs/tags/' + tag + '/Resources/' + path, {
    redirect: 'error',
    headers: {'User-Agent': 'IceMiceTV-Web'},
    signal: AbortSignal.timeout(5000),
    cf: {cacheEverything: true, cacheTtlByStatus: {'200-299': 86400, '400-599': 0}},
  });
}

async function remoteAsset(origin, tag, name, fetchPublic, cache) {
  const key = origin + '/_cache/assets/' + tag + '/' + name;
  const cached = cache && await cache.match(key).catch(() => undefined);
  if (cached) return cached;
  const [path, type] = releaseAsset(name);
  let upstream;
  try { upstream = await taggedFile(tag, path, fetchPublic); }
  catch { return textResponse('Tagged release asset fetch failed.', 502); }
  if (!upstream.ok) return textResponse('Release asset unavailable.', upstream.status === 404 ? 404 : 502);
  const response = textResponse(upstream.body, 200, type, {'Cache-Control': 'public, max-age=604800'});
  if (cache) await cache.put(key, response.clone()).catch(() => {});
  return response;
}

function downloadLink(tag) {
  const version = tag.slice(1);
  const zip = github + '/releases/download/' + tag + '/IceMiceTV-' + version + '-macOS.zip';
  return '<a class="download" href="' + zip + '">Download for Mac · ' + version + '</a>';
}

function navigation(page) {
  const link = (path, label) => '<a href="' + path + '"' +
    (page === path ? ' aria-current="page"' : '') + '>' + label + '</a>';
  const layout = page === '/watch' ? '<label for="layout">Layout</label><select id="layout">' +
    '<option value="auto">Automatic</option><option value="side">Side by Side</option>' +
    '<option value="stack">Stacked</option></select>' : '';
  return '<nav class="app-tabs" aria-label="IceMiceTV">' + link('/', 'Guide') +
    link('/watch', 'Watch') + link('/scores', 'Scores') + '</nav><div class="shell-controls">' + layout +
    '<button id="fullscreen" type="button" hidden' + (page === '/watch' ?
      ' title="Expand the Watch board. LiveBarn video opens separately."' : '') + '>Full Screen</button></div>';
}

function watchPane(pane) {
  return `<section class="rink-pane" id="pane-${pane}" aria-label="Rink ${pane}">
    <div class="rink-strip"><div class="rink-heading"><h2>Rink ${pane}</h2><span class="rink-status">No rink selected</span></div>
    <div class="rink-controls"><button type="button" class="choose" aria-label="Choose a rink for ${pane}">Choose a rink…</button><button type="button" hidden class="clear">Clear</button></div></div>
    <div class="rink-screen"><h3 class="rink-title">Choose a rink to start.</h3><p class="rink-detail" hidden></p>
    <a hidden class="ui-button player-link" target="_blank" rel="noopener noreferrer">Open LiveBarn player ↗</a>
    <p hidden class="player-note">Playback and sign-in open in a separate window.</p></div></section>`;
}

function guideHTML(html, tag) {
  // The guide markup and its scripts come from the same published tag. Keep its
  // relative asset links together even if a release lands while a page is open.
  const base = '<base href="/r/' + tag + '/">';
  const nav = navigation('/');
  const originalNav = /<nav\b[^>]*class=["']score-links["'][^>]*>[\s\S]*?<\/nav>/i;
  html = html.replace('</head>', '<link rel="stylesheet" href="/shell.css"><script defer src="/shell.js"></script><script defer src="/guide-watch.js"></script></head>');
  html = html.replace(/<head\b[^>]*>/i, '$&' + base);
  html = html.replace(/<body\b/i, '$& data-page="guide"');
  html = html.replace(/<\/main>/i, '<div class="download-footer">' + downloadLink(tag) + '</div>$&');
  return originalNav.test(html) ? html.replace(originalNav, nav) : html.replace(/<body\b[^>]*>/i, '$&' + nav);
}

async function route(request, env, fetchPublic, cache, ctx) {
  const {origin, pathname} = new URL(request.url);
  if (pathname === '/viewer.json') return Response.json({mac: false});
  if (pathname === '/favicon.ico') return new Response(null, {status: 204});
  const api = pathname.match(/^\/api\/(team|box)\/([1-9]\d{0,8})\/([1-9]\d{0,9})$/);
  if (api) return scoreboardAPI(api[1], Number(api[2]), Number(api[3]), fetchPublic);
  if (['/scores.js','/scores.css','/shell.css','/shell.js','/watch.js','/guide-watch.js','/rink-resolver.js'].includes(pathname)) {
    return staticFile(origin, env, pathname);
  }
  const match = pathname.match(/^\/r\/(v\d+\.\d+\.\d+)\/((?:[\w-][\w.-]*\/)*[\w-][\w.-]*\.[\w]+)$/);
  const asset = match && releaseAsset(match[2]);
  if (asset) {
    const [, tag, name] = match;
    if (bundledTags.has(tag) && bundledAssets.has(name)) {
      const file = await staticFile(origin, env, '/bundled/' + tag + '/' + name);
      if (!file.ok) return textResponse('Bundled release asset unavailable.', 502);
      return textResponse(file.body, 200, asset[1], {'Cache-Control': 'public, max-age=604800'});
    }
    return remoteAsset(origin, tag, name, fetchPublic, cache);
  }
  if (!['/', '/scores', '/watch', '/version.json'].includes(pathname)) return textResponse('Page not found.', 404);
  const {tag, guide} = await latestRelease(origin, fetchPublic, cache, ctx);
  const headers = {'X-IceMiceTV-Release': tag, 'X-IceMiceTV-Bundled-Release': bundledTag,
    'Referrer-Policy': 'strict-origin-when-cross-origin'};
  if (pathname === '/version.json') {
    return textResponse(JSON.stringify({tag, release: github + '/releases/tag/' + tag}), 200, 'application/json', headers);
  }
  let html;
  if (pathname === '/scores' || pathname === '/watch') {
    const template = await staticFile(origin, env, pathname + '.html');
    if (!template.ok) throw new Error('Scores template unavailable');
    html = (await template.text()).replaceAll('__TAG__', tag).replace('<!-- navigation -->', navigation(pathname))
      .replace('<!-- download -->', '<div class="download-footer">' + downloadLink(tag) + '</div>');
    if (pathname === '/watch') html = html.replace('<!-- panes -->', ['A','B'].map(watchPane).join(''));
  } else {
    if (guide) html = guideHTML(guide, tag);
    else {
      const template = await staticFile(origin, env, '/bundled/' + bundledTag + '/guide.txt');
      if (!template.ok) throw new Error('Bundled guide unavailable');
      html = guideHTML(await template.text(), tag);
    }
  }
  return textResponse(html, 200, 'text/html; charset=utf-8', headers);
}

export async function serve(request, env, fetchPublic = fetch, cache = globalThis.caches?.default, ctx) {
  if (!['GET', 'HEAD'].includes(request.method)) return textResponse('Use GET or HEAD.', 405, 'text/plain', {Allow: 'GET, HEAD'});
  let response;
  try {
    response = await route(request, env, fetchPublic, cache, ctx);
  } catch {
    response = textResponse('IceMiceTV could not load its published release. Please retry shortly. ' +
      github + '/releases/latest', 503, 'text/plain; charset=utf-8', {'Retry-After': '60'});
  }
  return request.method === 'HEAD' ? new Response(null, response) : response;
}

export default {fetch(request, env, ctx) { return serve(request, env, fetch, globalThis.caches?.default, ctx); }};
