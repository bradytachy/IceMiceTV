'use strict';
const get = id => document.getElementById(id);
const board = get('rink-board');
const dialog = get('chooser');
const key = 'icemicetv.web.watch.v1';
const preferenceKey = 'icemicetv.web.preferred-sheets.v1';
const {resolver, identity, words, nextFixture} = IceMiceRinkResolver;
const resolveRink = resolver(catalog.venues);
function read(name, fallback) {
  try { return JSON.parse(localStorage.getItem(name)) ?? fallback; } catch { return fallback; }
}
let saved = read(key, {});
if (!saved || typeof saved !== 'object') saved = {};
let layout = ['auto','side','stack'].includes(saved.layout) ? saved.layout : 'auto';
const picks = {A: null, B: null};
const normalize = value => words(value).join(' ');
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
  panel.querySelector('.rink-detail').hidden = !rink?.surface;
  const player = panel.querySelector('.player-link');
  player.hidden = !rink;
  if (rink) player.href = 'https://watch.livebarn.com/en/video/' + rink.id + '/live';
  else player.removeAttribute('href');
  panel.querySelector('.player-note').hidden = !rink;
  panel.querySelector('.clear').hidden = !rink;
}
let editing = 'A';
let lastLookup = 0;
let scheduled = null;
let candidate = null;
const confirm = get('confirm-rink');
const remember = get('remember-sheet');
const preferences = () => {
  const saved = read(preferenceKey, {});
  return saved && typeof saved === 'object' && !Array.isArray(saved) ? saved : {};
};
function applyRink(rink) {
  picks[editing] = rink; paint(editing); persist(); dialog.close();
}
function syncCandidate(matches) {
  if (scheduled && !matches.some(rink => rink.id === candidate)) candidate = null;
  confirm.disabled = !candidate;
  remember.disabled = !candidate || !scheduled?.ids?.includes(candidate);
}
function list() {
  const terms = words(get('rink-search').value);
  const favorites = read('icemicetv.favorites', read('icemice.favorites', read('rinkguide.favorites', [])));
  const onlySaved = get('saved-only').checked;
  const query = get('rink-search').value;
  const matches = rinks.filter(r => (!onlySaved || Array.isArray(favorites) && favorites.includes(r.venueId)) &&
    (scheduled?.ids ? scheduled.ids.includes(r.id) : true) &&
    (scheduled?.ids && query === scheduled.query || terms.every(w => r.search.includes(w))));
  const shown = matches.slice(0,60);
  syncCandidate(shown);
  get('rink-count').textContent = matches.length > 60 ? 'Showing 60 of ' + matches.length + ' surfaces. Refine your search.' :
    matches.length ? matches.length + ' matching surfaces' : 'No matching surfaces.';
  get('rink-options').replaceChildren(...shown.map(rink => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = rink.venue + ' · ' + rink.surface;
    const place = document.createElement('small');
    place.textContent = rink.place;
    button.append(place);
    if (scheduled) button.setAttribute('aria-pressed', String(rink.id === candidate));
    button.onclick = () => {
      if (!scheduled) return applyRink(rink);
      candidate = rink.id;
      const buttons = get('rink-options').querySelectorAll('button');
      buttons.forEach(item => item.setAttribute('aria-pressed', String(item === button)));
      syncCandidate(shown);
    };
    return button;
  }));
  return matches.length;
}
function openChooser(pane, game, team = '') {
  lastLookup++;
  editing = pane;
  candidate = null;
  get('saved-only').checked = false;
  get('choose-title').textContent = 'Choose a rink for ' + pane;
  scheduled = game ? {...resolveRink(game), team} : null;
  const note = get('scheduled-rink-note');
  note.hidden = !scheduled;
  const searchAll = get('search-all-rinks');
  searchAll.hidden = !scheduled;
  get('scheduled-rink-actions').hidden = !scheduled;
  get('remember-sheet-control').hidden = !scheduled?.venue || !team;
  remember.checked = false;
  confirm.textContent = 'Confirm Rink ' + pane;
  get('rink-search').value = scheduled?.query || '';
  if (scheduled) {
    const saved = preferences()[team]?.[scheduled.venue];
    const remembered = scheduled.venue && scheduled.ids.includes(saved);
    candidate = scheduled.preselected || (remembered ? saved : null);
    remember.checked = Boolean(remembered);
    note.textContent = scheduled.preselected ? 'Published location matched. Confirm before changing this rink.' :
      remembered ? 'Your saved sheet is selected. Confirm before changing this rink.' :
      scheduled.ids.length ? 'Choose a matching surface and confirm.' :
      'No reliable catalog match. Use the search to choose a surface manually.';
    if (!scheduled.ids.length) scheduled.ids = null;
  }
  list();
  if (!dialog.open) dialog.showModal();
  get('rink-search').focus();
}
get('search-all-rinks').onclick = () => {
  if (!scheduled) return;
  scheduled.ids = null; scheduled.venue = null;
  candidate = null; remember.checked = false;
  get('remember-sheet-control').hidden = true;
  get('search-all-rinks').hidden = true;
  get('scheduled-rink-note').textContent = 'Search all venues. Choose a surface and confirm.';
  get('rink-search').value = '';
  list(); get('rink-search').focus();
};
confirm.onclick = () => {
  const rink = bySurface.get(candidate);
  if (!dialog.open || !scheduled || !rink || confirm.disabled) return;
  const {team,venue,ids} = scheduled;
  if (team && venue && ids?.includes(candidate)) {
    const values = preferences();
    const arenas = {...values[team]};
    if (remember.checked) arenas[venue] = candidate;
    else delete arenas[venue];
    if (Object.keys(arenas).length) values[team] = arenas;
    else delete values[team];
    try { localStorage.setItem(preferenceKey,JSON.stringify(values)); } catch {}
  }
  applyRink(rink);
};
dialog.addEventListener('close', () => { lastLookup++; scheduled = null; candidate = null; });
for (const pane of ['A','B']) {
  const panel = get('pane-' + pane);
  panel.querySelector('.choose').onclick = () => openChooser(pane);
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
  panel.querySelector('.clear').onclick = () => { lastLookup++; picks[pane] = null; paint(pane); persist(); };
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

const shortcuts = read('icemicetv.web.score-teams.v1', []);
const favorites = Array.isArray(shortcuts) ? shortcuts : [];
if (params.has('rink') && !params.has('surface')) {
  const team = params.get('team');
  const owner = team && favorites.find(f => identity(f) === team);
  openChooser(paneFromLink === 'B' ? 'B' : 'A', {location:params.get('rink'), sheet:params.get('sheet'),
    address:params.get('address')}, owner ? team : '');
  history.replaceState(null,'','/watch');
}

const target = () => get('team-pane').querySelector('input:checked').value;
for (const favorite of favorites) {
  if (typeof favorite?.name !== 'string' || !Array.isArray(favorite.registrations)) continue;
  const registrations = favorite.registrations.filter(r => Number.isSafeInteger(r?.season) && Number.isSafeInteger(r?.team));
  if (!registrations.length) continue;
  const button = document.createElement('button');
  button.textContent = favorite.name;
  button.type = 'button';
  button.onclick = async () => {
    const lookup = ++lastLookup;
    const pane = target();
    get('team-notice').textContent = 'Looking up the next game…';
    const results = await Promise.allSettled(registrations.map(async r => {
      const response = await fetch('/api/team/' + r.season + '/' + r.team);
      if (!response.ok) throw Error();
      return (await response.json()).next;
    }));
    if (lookup !== lastLookup || target() !== pane || dialog.open) return;
    const contenders = results.flatMap(r => r.status === 'fulfilled' && r.value ? [r.value] : []);
    const {game:next, conflict} = nextFixture(contenders);
    if (conflict) {
      get('team-notice').textContent = 'Schedules disagree. Check the fixture or choose a rink manually.';
      return;
    }
    if (!next) {
      get('team-notice').textContent = results.every(r => r.status === 'rejected') ?
        'Schedule unavailable. Choose a rink to watch.' : 'No upcoming rink listed. Choose a rink to watch.';
      return;
    }
    get('team-notice').textContent = [next.location,next.sheet].filter(Boolean).join(' · ');
    openChooser(pane, next, identity(favorite));
  };
  get('team-shortcuts').append(button); get('watch-teams').hidden = false;
}
get('team-pane').onchange = () => { lastLookup++; get('team-notice').textContent = ''; };
