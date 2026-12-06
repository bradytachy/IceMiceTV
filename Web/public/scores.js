const byId = id => document.getElementById(id);
const storageKey = 'icemicetv.web.score-teams.v1';
const positive = value => Number.isSafeInteger(value) && value > 0;
const valid = r => r && positive(r.season) && positive(r.team) &&
  [r.name, r.division, r.event].every(value => typeof value === 'string');
const idOf = r => r.season + '/' + r.team;
const label = r => [r.name, r.division].filter(Boolean).join(' · ');
const normal = value => value.normalize('NFKD').replace(/\p{Mark}/gu, '').toLowerCase();
let favorites = [];
try {
  const stored = JSON.parse(localStorage.getItem(storageKey) || '[]');
  if (Array.isArray(stored)) favorites = stored.filter(f => typeof f?.name === 'string' &&
    Array.isArray(f.registrations) && f.registrations.length && f.registrations.every(valid));
} catch { /* The scoreboard also works with storage disabled. */ }
let directory = [];
let selected;
let loaded = false;
let directoryError = false;

function teamButton(name, detail, action, current) {
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'team-choice';
  button.textContent = name;
  button.setAttribute('aria-pressed', String(Boolean(current)));
  if (detail) {
    const subtitle = document.createElement('small');
    subtitle.textContent = detail;
    button.append(subtitle);
  }
  button.addEventListener('click', action);
  return button;
}

function renderSearch() {
  const words = normal(byId('team-search').value.trim()).split(/\s+/).filter(Boolean);
  const results = words.length ? directory.filter(item => words.every(word => item.search.includes(word))) : [];
  byId('lookup-status').textContent = directoryError ? 'Team directory unavailable. You can still open a saved team or search GameSheet.' :
    !loaded ? 'Loading the team directory…' : !words.length ? '' :
    results.length > 24 ? 'Showing the first 24 matches. Add a division or tournament to narrow the list.' :
    results.length ? results.length + (results.length === 1 ? ' registration' : ' registrations') : 'No matching registrations.';
  byId('matches').replaceChildren(...results.slice(0, 24).map(({r}) =>
    teamButton(label(r), r.event, () => select(r), selected && idOf(selected) === idOf(r))));
}

function groupFor(r) {
  return r && favorites.find(f => f.registrations.some(item => idOf(item) === idOf(r)));
}

function renderFavorites() {
  const owner = groupFor(selected);
  byId('favorites').hidden = !favorites.length;
  byId('favorite-list').replaceChildren(...favorites.map(f =>
    teamButton(f.name, f.registrations.length > 1 ? f.registrations.length + ' competitions' : '',
      () => select(f.registrations[0]), owner === f)));
  if (!selected) return;
  byId('competition-control').hidden = !owner || owner.registrations.length < 2;
  byId('competition-list').replaceChildren(...(owner?.registrations || []).map(r =>
    new Option(r.event + (r.division ? ' · ' + r.division : ''), idOf(r), false, idOf(r) === idOf(selected))));
  byId('save-control').hidden = Boolean(owner) || !favorites.length;
  byId('save-to').replaceChildren(new Option('New favorite', ''), ...favorites.map((f, i) => new Option(f.name, String(i))));
  byId('save').textContent = owner ? 'Remove registration' : 'Save registration';
}

function select(r, updateUrl = true) {
  selected = r;
  byId('empty').hidden = Boolean(r);
  byId('selection').hidden = !r;
  byId('save-status').textContent = '';
  if (r) {
    byId('team-name').textContent = label(r);
    byId('competition').textContent = r.event;
    const url = new URL('https://gamesheetstats.com/seasons/' + r.season + '/games');
    url.searchParams.set('filter[team]', r.team);
    byId('provider').href = url.href;
    if (byId('games').getAttribute('src') !== url.href) byId('games').src = url.href;
    if (updateUrl) history.replaceState(null, '', '/scores?season=' + r.season + '&team=' + r.team);
  }
  renderFavorites();
  renderSearch();
}

byId('team-search').addEventListener('input', renderSearch);
byId('competition-list').addEventListener('change', event => {
  const r = groupFor(selected)?.registrations.find(item => idOf(item) === event.target.value);
  if (r) select(r);
});
byId('save').addEventListener('click', () => {
  if (!selected) return;
  const owner = groupFor(selected);
  if (owner) {
    owner.registrations = owner.registrations.filter(r => idOf(r) !== idOf(selected));
    favorites = favorites.filter(f => f.registrations.length);
  } else {
    const target = byId('save-to').value;
    if (target !== '' && favorites[Number(target)]) favorites[Number(target)].registrations.push(selected);
    else favorites.push({name: label(selected), registrations: [selected]});
  }
  try {
    localStorage.setItem(storageKey, JSON.stringify(favorites));
    byId('save-status').textContent = owner ? 'Registration removed.' : 'Registration saved on this device.';
  } catch { byId('save-status').textContent = 'Available for this visit. Browser storage is unavailable.'; }
  renderFavorites();
});

const query = new URLSearchParams(location.search);
const wanted = query.get('season') + '/' + query.get('team');
const stored = favorites.flatMap(f => f.registrations).find(r => idOf(r) === wanted);
if (stored || (!query.has('team') && favorites.length)) select(stored || favorites[0].registrations[0], false);
else renderFavorites();

try {
  const response = await fetch(document.body.dataset.directory);
  if (!response.ok) throw new Error();
  const {events} = await response.json();
  for (const event of events) {
    for (const team of event.teams) {
      const r = {season: event.id, team: team.id, name: team.name, division: team.division || '', event: event.title};
      if (valid(r)) directory.push({r, search: normal([r.name, r.division, r.event].join(' '))});
    }
  }
  loaded = true;
  if (!selected) {
    const result = directory.find(({r}) => idOf(r) === wanted);
    if (result) select(result.r, false);
  }
} catch { directoryError = true; }
renderSearch();
