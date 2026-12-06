const repository = 'bradytachy/IceMiceTV';
const github = 'https://github.com/' + repository;
const tagPattern = /^v\d+\.\d+\.\d+$/;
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

async function latestRelease(origin, fetchPublic, cache) {
  const key = origin + '/_cache/latest-release';
  const cached = cache && await cache.match(key).catch(() => undefined);
  const saved = cached && await cached.json();
  if (saved && tagPattern.test(saved.tag) && Date.now() - saved.checkedAt < minute) return saved.tag;
  try {
    const response = await fetchPublic('https://api.github.com/repos/' + repository + '/releases/latest', {
      headers: {'User-Agent': 'IceMiceTV-Web', Accept: 'application/vnd.github+json'},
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
    if (cache) await cache.put(key, new Response(JSON.stringify({tag, checkedAt: Date.now()}), {
      headers: {'Cache-Control': 'public, max-age=604800', 'Content-Type': 'application/json'},
    })).catch(() => {});
    return tag;
  } catch (error) {
    if (saved && tagPattern.test(saved.tag)) return saved.tag;
    throw error;
  }
}

function taggedFile(tag, path, fetchPublic) {
  return fetchPublic('https://raw.githubusercontent.com/' + repository + '/refs/tags/' + tag + '/Resources/' + path, {
    redirect: 'error',
    cf: {cacheEverything: true, cacheTtlByStatus: {'200-299': 86400, '400-599': 0}},
  });
}

function navigation(tag, page) {
  const link = (path, label) => '<a href="' + path + '"' +
    (page === path ? ' aria-current="page"' : '') + '>' + label + '</a>';
  const version = tag.slice(1);
  const zip = github + '/releases/download/' + tag + '/IceMiceTV-' + version + '-macOS.zip';
  return '<nav class="score-links" aria-label="IceMiceTV">' + link('/', 'Venue guide') +
    link('/scores', 'Scores') + link(zip, 'Download for Mac · ' + version) + '</nav>';
}

function guideHTML(html, tag) {
  // The guide markup and its scripts come from the same published tag. Keep its
  // relative asset links together even if a release lands while a page is open.
  const base = '<base href="/r/' + tag + '/">';
  const nav = navigation(tag, '/');
  const originalNav = /<nav\b[^>]*class=["']score-links["'][^>]*>[\s\S]*?<\/nav>/i;
  html = html.replace(/<head\b[^>]*>/i, '$&' + base);
  return originalNav.test(html) ? html.replace(originalNav, nav) : html.replace(/<body\b[^>]*>/i, '$&' + nav);
}

async function route(request, env, fetchPublic, cache) {
  const {origin, pathname} = new URL(request.url);
  if (pathname === '/viewer.json') return Response.json({mac: false});
  if (pathname === '/favicon.ico') return new Response(null, {status: 204});
  if (pathname === '/scores.js' || pathname === '/scores.css') {
    return env.ASSETS.fetch(new Request(new URL(pathname, origin)));
  }
  const match = pathname.match(/^\/r\/(v\d+\.\d+\.\d+)\/((?:[\w-][\w.-]*\/)*[\w-][\w.-]*\.[\w]+)$/);
  const asset = match && releaseAsset(match[2]);
  if (asset) {
    const [path, type] = asset;
    const upstream = await taggedFile(match[1], path, fetchPublic);
    if (!upstream.ok) return textResponse('Release asset unavailable.', upstream.status === 404 ? 404 : 502);
    return textResponse(upstream.body, 200, type, {'Cache-Control': 'public, max-age=86400'});
  }
  if (!['/', '/scores', '/version.json'].includes(pathname)) return textResponse('Page not found.', 404);
  const tag = await latestRelease(origin, fetchPublic, cache);
  const headers = {'X-IceMiceTV-Release': tag, 'Referrer-Policy': 'strict-origin-when-cross-origin'};
  if (pathname === '/version.json') {
    return textResponse(JSON.stringify({tag, release: github + '/releases/tag/' + tag}), 200, 'application/json', headers);
  }
  let html;
  if (pathname === '/scores') {
    const template = await env.ASSETS.fetch(new Request(new URL('/scores.html', origin)));
    if (!template.ok) throw new Error('Scores template unavailable');
    html = (await template.text()).replaceAll('__TAG__', tag).replace('<!-- navigation -->', navigation(tag, '/scores'));
  } else {
    const guide = await taggedFile(tag, 'web/index.html', fetchPublic);
    if (!guide.ok) throw new Error('Tagged guide unavailable');
    html = guideHTML(await guide.text(), tag);
  }
  return textResponse(html, 200, 'text/html; charset=utf-8', headers);
}

export async function serve(request, env, fetchPublic = fetch, cache = globalThis.caches?.default) {
  if (!['GET', 'HEAD'].includes(request.method)) return textResponse('Use GET or HEAD.', 405, 'text/plain', {Allow: 'GET, HEAD'});
  let response;
  try {
    response = await route(request, env, fetchPublic, cache);
  } catch {
    response = textResponse('IceMiceTV could not load its published release. Please retry shortly. ' +
      github + '/releases/latest', 503, 'text/plain; charset=utf-8', {'Retry-After': '60'});
  }
  return request.method === 'HEAD' ? new Response(null, response) : response;
}

export default {fetch(request, env) { return serve(request, env); }};
