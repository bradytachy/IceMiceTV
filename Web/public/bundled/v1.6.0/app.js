'use strict';

const el = id => document.getElementById(id);
function create(tag, value = '') {
  const node = document.createElement(tag);
  node.textContent = value;
  return node;
}
function normalized(value) {
  return String(value || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
}
function sports(surface) {
  return (surface.sports || '').split(',').map(sport => sport.trim()).filter(Boolean);
}

// The bundled Mac Guide receives its score shortcuts directly from the app.
if (location.protocol === 'file:' && window.iceMiceTVEmbeddedGuide === true) {
  const openTeam = id => window.webkit.messageHandlers.iceMiceTVTeams.postMessage(id);
  el('add-team').onclick = () => openTeam('add');
  window.iceMiceTVShowTeams = teams => {
    const items = teams.map(team => {
      const item = create('li');
      const button = create('button');
      button.type = 'button';
      button.className = 'team-shortcut';
      const label = create('span', team.name);
      if (team.division) label.append(create('small', team.division));
      const arrow = create('span', '›');
      arrow.setAttribute('aria-hidden', 'true');
      button.append(label, arrow);
      button.setAttribute('aria-label', 'View scores for ' + [team.name, team.division].filter(Boolean).join(', '));
      button.onclick = () => openTeam(team.id);
      item.append(button);
      return item;
    });
    el('team-list').replaceChildren(...items);
    el('empty-teams').hidden = items.length > 0;
    el('favorite-teams').hidden = false;
  };
}

let favorites;
try {
  const saved = window.iceMiceTVSavedFavorites ?? JSON.parse(localStorage.getItem('icemicetv.favorites') ??
    localStorage.getItem('icemice.favorites') ?? localStorage.getItem('rinkguide.favorites') ?? '[]');
  favorites = new Set(saved);
} catch { favorites = new Set(); }

const collator = new Intl.Collator(undefined, {sensitivity: 'base', numeric: true});
const entries = catalog.venues.map(venue => {
  const acronym = venue.name.split(/\s+/).map(word => word[0]).join('');
  const search = normalized([venue.name, acronym, venue.city, venue.state, venue.country,
    ...venue.surfaces.map(surface => surface.name)].filter(Boolean).join(' '));
  return {venue, search, sports: new Set(venue.surfaces.flatMap(sports))};
});
const pageSize = 24;
let matches = [];
let page = 0;

function addOptions(select, values) {
  for (const value of [...new Set(values.filter(Boolean))].sort(collator.compare)) {
    select.add(new Option(value, value));
  }
}
addOptions(el('country'), entries.map(({venue}) => venue.country));
addOptions(el('sport'), entries.flatMap(entry => [...entry.sports]));
function updateRegions() {
  const selected = el('region').value;
  const country = el('country').value;
  const regions = entries.filter(({venue}) => !country || venue.country === country).map(({venue}) => venue.state);
  el('region').replaceChildren(new Option('All regions', ''));
  addOptions(el('region'), regions);
  el('region').value = regions.includes(selected) ? selected : '';
}
updateRegions();

const number = new Intl.NumberFormat();
const surfaceCount = entries.reduce((sum, {venue}) => sum + venue.surfaces.length, 0);
el('summary').textContent = number.format(entries.length) + ' venues · ' + number.format(surfaceCount) + ' surfaces';
el('stamp').textContent = 'LiveBarn catalog snapshot · ' + catalog.date.slice(0, 10) +
  ' · Surface status reflects the catalog at retrieval.';

let macViewer = location.protocol === 'file:' ? true : null;
if (macViewer === null) {
  fetch('/viewer.json').then(response => response.json())
    .then(viewer => { macViewer = viewer.mac === true; })
    .catch(() => { macViewer = false; })
    .finally(() => renderPage());
}
function paneActions(surface) {
  const buttons = create('div');
  buttons.className = 'pane-actions';
  const feedback = create('small');
  feedback.setAttribute('aria-live', 'polite');
  for (const [index, label] of ['A', 'B'].entries()) {
    const pane = index + 1;
    const button = create('button', (macViewer === false ? 'Open window ' : 'Play on rink ') + label);
    button.disabled = macViewer === null;
    button.onclick = async () => {
      if (location.protocol === 'file:') {
        location.href = 'icemicetv://screen/' + pane + '/' + surface.id;
      } else if (macViewer) {
        try {
          const response = await fetch('/screen/' + pane + '/' + surface.id, {
            method: 'POST', headers: {'X-IceMiceTV': 'tune'}
          });
          if (!response.ok) throw Error();
          feedback.textContent = 'Sent to rink ' + label;
        } catch { feedback.textContent = 'Could not reach the Mac viewer.'; }
      } else {
        window.open('https://watch.livebarn.com/en/video/' + surface.id + '/live', 'IceMiceTV_' + label,
          'popup,width=820,height=640');
      }
    };
    buttons.append(button);
  }
  buttons.append(feedback);
  return buttons;
}
function link(title, url) {
  const anchor = create('a', title);
  anchor.href = url;
  return anchor;
}
function surfaceRow(surface) {
  const row = create('li', [surface.name, surface.sports].filter(Boolean).join(' · '));
  const details = [surface.status, surface.modes].filter(Boolean).join(' · ');
  if (details) row.append(create('small', details));
  row.append(paneActions(surface));
  if (macViewer === false) {
    row.append(link('Watch ' + surface.name + ' live ↗', 'https://watch.livebarn.com/en/video/' + surface.id + '/live'));
  }
  return row;
}
function venueCard(venue, sport) {
  const card = create('article');
  const fav = create('button');
  fav.className = 'fav';
  fav.setAttribute('aria-label', 'Favorite ' + venue.name);
  function showFavorite() {
    fav.textContent = favorites.has(venue.id) ? '★ Saved' : '☆ Save';
    fav.setAttribute('aria-pressed', String(favorites.has(venue.id)));
  }
  showFavorite();
  fav.onclick = () => {
    if (favorites.has(venue.id)) favorites.delete(venue.id);
    else favorites.add(venue.id);
    try { localStorage.setItem('icemicetv.favorites', JSON.stringify([...favorites])); } catch {}
    if (location.protocol === 'file:') window.webkit?.messageHandlers?.iceMiceTVFavorites?.postMessage([...favorites]);
    if (el('saved').checked) filterVenues(false);
    else showFavorite();
  };
  card.append(fav, create('h2', venue.name));
  const place = [venue.city, venue.state, venue.country].filter(Boolean).join(', ');
  card.append(create('p', [place, venue.status].filter(Boolean).join(' · ')));
  const surfaceList = sport ? venue.surfaces.filter(surface => sports(surface).includes(sport)) : venue.surfaces;
  if (!surfaceList.length) {
    card.append(create('small', 'No surfaces listed'));
    return card;
  }
  const details = create('details');
  details.append(create('summary', surfaceList.length + (surfaceList.length === 1 ? ' surface' : ' surfaces')));
  // Opening a venue creates its player controls once, keeping the initial list small.
  function expand() {
    if (!details.open || details.childElementCount > 1) return;
    if (venue.address) details.append(create('p', venue.address));
    const list = create('ul');
    for (const surface of surfaceList) list.append(surfaceRow(surface));
    details.append(list);
    if (macViewer === false) details.append(link('Open LiveBarn venue search ↗', 'https://watch.livebarn.com/en/venue'));
  }
  details.addEventListener('toggle', expand);
  card.append(details);
  return card;
}
function renderPage(scroll = false) {
  const first = page * pageSize;
  const last = Math.min(first + pageSize, matches.length);
  const sport = el('sport').value;
  el('list').replaceChildren(...matches.slice(first, last).map(({venue}) => venueCard(venue, sport)));
  el('count').textContent = matches.length === 0 ? 'No venues match these filters.' :
    'Showing ' + number.format(first + 1) + '–' + number.format(last) + ' of ' + number.format(matches.length) +
      (matches.length === 1 ? ' venue' : ' venues');
  el('paging').hidden = matches.length <= pageSize;
  el('previous').disabled = page === 0;
  el('next').disabled = last >= matches.length;
  if (scroll) {
    el('count').focus({preventScroll: true});
    el('count').scrollIntoView({block: 'start'});
  }
}
function filterVenues(resetPage = true) {
  const terms = normalized(el('query').value).trim().split(/\s+/).filter(Boolean);
  const country = el('country').value;
  const region = el('region').value;
  const sport = el('sport').value;
  const saved = el('saved').checked;
  matches = entries.filter(entry => {
    const {venue} = entry;
    return (!country || venue.country === country) && (!region || venue.state === region) &&
      (!sport || entry.sports.has(sport)) && (!saved || favorites.has(venue.id)) &&
      terms.every(term => entry.search.includes(term));
  });
  page = resetPage ? 0 : Math.max(0, Math.min(page, Math.ceil(matches.length / pageSize) - 1));
  renderPage();
}
el('query').addEventListener('input', () => filterVenues());
for (const id of ['region', 'sport', 'saved']) el(id).addEventListener('change', () => filterVenues());
el('country').addEventListener('change', () => { updateRegions(); filterVenues(); });
el('previous').onclick = () => { if (page > 0) { page--; renderPage(true); } };
el('next').onclick = () => { if ((page + 1) * pageSize < matches.length) { page++; renderPage(true); } };
filterVenues();
