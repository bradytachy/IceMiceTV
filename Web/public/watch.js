'use strict';
const get = id => document.getElementById(id);
const room = get('watch-room');
const board = get('rink-board');
const dialog = get('chooser');
const key = 'icemicetv.web.watch.v1';
function read(name, fallback) {
  try { return JSON.parse(localStorage.getItem(name)) ?? fallback; } catch { return fallback; }
}
let saved = read(key, {});
if (!saved || typeof saved !== 'object') saved = {};
let layout = ['auto','side','stack'].includes(saved.layout) ? saved.layout : 'auto';
const picks = {A: null, B: null};
const normalize = value => String(value || '').normalize('NFKD').replace(/\p{Mark}/gu, '').toLowerCase();
const rinks = catalog.venues.flatMap(venue => venue.surfaces.map(surface => ({
  id: String(surface.id), venueId: venue.id, venue: venue.name, surface: surface.name,
  place: [venue.city, venue.state].filter(Boolean).join(', '),
  search: normalize([venue.name, surface.name, venue.city, venue.state, venue.country].join(' '))
})));
const bySurface = new Map(rinks.map(rink => [rink.id, rink]));
const params = new URLSearchParams(location.search);
const paneFromLink = params.get('pane');
for (const pane of ['A','B']) {
  picks[pane] = bySurface.get(String(saved[pane])) || null;
  if (pane === paneFromLink && bySurface.has(params.get('surface'))) picks[pane] = bySurface.get(params.get('surface'));
}
function persist() {
  try { localStorage.setItem(key, JSON.stringify({A: picks.A?.id, B: picks.B?.id, layout})); } catch {}
}
function paint(pane) {
  const panel = get('pane-' + pane);
  const rink = picks[pane];
  panel.querySelector('.rink-status').textContent = rink?.place || 'No rink selected';
  panel.querySelector('.rink-title').textContent = rink?.venue || 'Choose a rink to start.';
  panel.querySelector('.rink-detail').textContent = rink?.surface || '';
  const player = panel.querySelector('.player-link');
  player.hidden = !rink;
  if (rink) player.href = 'https://watch.livebarn.com/en/video/' + rink.id + '/live';
  else player.removeAttribute('href');
  panel.querySelector('.player-note').hidden = !rink;
  panel.querySelector('.clear').hidden = !rink;
}
let editing = 'A';
function list() {
  const words = normalize(get('rink-search').value).trim().split(/\s+/).filter(Boolean);
  const favorites = read('icemicetv.favorites', read('icemice.favorites', read('rinkguide.favorites', [])));
  const onlySaved = get('saved-only').checked;
  const matches = rinks.filter(r => (!onlySaved || Array.isArray(favorites) && favorites.includes(r.venueId)) &&
    words.every(w => r.search.includes(w)));
  get('rink-count').textContent = matches.length > 60 ? 'Showing 60 of ' + matches.length + ' surfaces. Refine your search.' :
    matches.length ? matches.length + ' matching surfaces' : 'No matching surfaces.';
  get('rink-options').replaceChildren(...matches.slice(0,60).map(rink => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = rink.venue + ' · ' + rink.surface;
    const place = document.createElement('small');
    place.textContent = rink.place;
    button.append(place);
    button.onclick = () => { picks[editing] = rink; paint(editing); persist(); dialog.close(); };
    return button;
  }));
}
for (const pane of ['A','B']) {
  const panel = get('pane-' + pane);
  panel.querySelector('.choose').onclick = () => {
    editing = pane;
    get('choose-title').textContent = 'Choose a rink for ' + pane;
    get('rink-search').value = '';
    get('saved-only').checked = false;
    list(); dialog.showModal(); get('rink-search').focus();
  };
  panel.querySelector('.player-link').onclick = event => {
    if (!picks[pane] || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    const screen = window.screen;
    const stacked = layout === 'stack' || layout === 'auto' && matchMedia('(max-width:760px)').matches;
    const width = Math.floor(screen.availWidth / (stacked ? 1 : 2));
    const height = Math.floor(screen.availHeight / (stacked ? 2 : 1));
    const left = (screen.availLeft || 0) + (pane === 'B' && !stacked ? width : 0);
    const top = (screen.availTop || 0) + (pane === 'B' && stacked ? height : 0);
    const popup = window.open('about:blank', '_blank', 'popup,width=' + width + ',height=' + height + ',left=' + left + ',top=' + top);
    if (popup) {
      popup.opener = null;
      popup.location.href = panel.querySelector('.player-link').href;
      event.preventDefault();
    }
  };
  panel.querySelector('.clear').onclick = () => { picks[pane] = null; paint(pane); persist(); };
  paint(pane);
}
if (params.has('surface') && ['A','B'].includes(paneFromLink)) {
  persist(); history.replaceState(null, '', '/watch');
}
get('rink-search').oninput = list;
get('saved-only').onchange = list;
get('layout').value = layout;
board.dataset.layout = layout;
get('layout').onchange = event => { layout = event.target.value; board.dataset.layout = layout; persist(); };
const full = get('fullscreen');
full.hidden = !room.requestFullscreen;
full.onclick = async () => {
  try { if (document.fullscreenElement) await document.exitFullscreen(); else await room.requestFullscreen(); }
  catch { full.hidden = true; }
};
document.addEventListener('fullscreenchange', () => { full.textContent = document.fullscreenElement ? 'Exit Full Screen' : 'Full Screen'; });

const suggested = params.get('rink');
if (suggested && !params.has('surface')) {
  get('pane-A').querySelector('.choose').click();
  get('rink-search').value = suggested.slice(0,160);
  list();
  history.replaceState(null,'','/watch');
}

const shortcuts = read('icemicetv.web.score-teams.v1', []);
let lastLookup = 0;
for (const favorite of Array.isArray(shortcuts) ? shortcuts : []) {
  if (!favorite || !Array.isArray(favorite.registrations) || !favorite.registrations.length) continue;
  const registrations = favorite.registrations.filter(r => Number.isSafeInteger(r?.season) && Number.isSafeInteger(r?.team));
  if (!registrations.length) continue;
  const button = document.createElement('button');
  button.textContent = favorite.name;
  button.type = 'button';
  button.onclick = async () => {
    const lookup = ++lastLookup;
    const pane = get('team-pane').value;
    get('team-notice').textContent = 'Looking up the next game…';
    const results = await Promise.allSettled(registrations.map(async r => {
      const response = await fetch('/api/team/' + r.season + '/' + r.team);
      if (!response.ok) throw Error();
      return (await response.json()).next;
    }));
    if (lookup !== lastLookup || get('team-pane').value !== pane || dialog.open) return;
    const next = results.filter(r => r.status === 'fulfilled' && r.value).map(r => r.value)
      .sort((a,b) => Number(b.state === 'live')-Number(a.state === 'live') || Date.parse(a.time)-Date.parse(b.time))[0];
    if (!next?.location) {
      get('team-notice').textContent = results.every(r => r.status === 'rejected') ?
        'Schedule unavailable. Choose a rink to watch.' : 'No upcoming rink listed. Choose a rink to watch.';
      return;
    }
    get('team-notice').textContent = next.location;
    get('pane-' + pane).querySelector('.choose').click();
    get('rink-search').value = next.location;
    list();
  };
  get('team-shortcuts').append(button); get('watch-teams').hidden = false;
}
get('team-pane').onchange = () => { lastLookup++; get('team-notice').textContent = ''; };
