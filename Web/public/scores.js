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

function node(tag, text, className) {
  const element = document.createElement(tag);
  if (text) element.textContent = text;
  if (className) element.className = className;
  return element;
}
function action(label, handler) {
  const button = node('button', label);
  button.type = 'button'; button.addEventListener('click', handler);
  return button;
}
function link(text, url) {
  const a = node('a', text);
  a.href = url; a.target = '_blank'; a.rel = 'noopener noreferrer'; return a;
}
const feeds = new Map();
function data(path) {
  if (!feeds.has(path)) feeds.set(path, fetch(path).then(r => {
    if (!r.ok) throw Error('GameSheet unavailable'); return r.json();
  }).catch(error => { feeds.delete(path); throw error; }));
  return feeds.get(path);
}
function gameLine(game, final) {
  const row = node('div', '', 'game-row');
  const detail = node('div');
  const score = final ? game.away + ' ' + game.awayGoals + ' – ' + game.homeGoals + ' ' + game.home :
    (game.state === 'live' ? 'Live · ' : '') + game.away + ' at ' + game.home;
  detail.append(node('strong', score), node('small', [new Date(game.time).toLocaleString(undefined,
    {dateStyle:'medium', timeStyle:'short'}), game.location].filter(Boolean).join(' · ')));
  row.append(detail, link(final ? 'Box score ↗' : 'Game details ↗',
    'https://gamesheetstats.com/seasons/' + game.season + '/games/' + game.id));
  if (!final && game.location) {
    const tune = node('a', 'Find rink in Watch'); tune.href = '/watch?rink=' + encodeURIComponent(game.location);
    detail.append(tune);
  }
  if (final) data('/api/box/' + game.season + '/' + game.id).then(box => {
    for (const [key, name] of [['away',game.away],['home',game.home]]) {
      const side = box[key];
      if (!side) continue;
      if (Number.isInteger(side.shots)) detail.append(node('small', name + ' · Shots on goal: ' + side.shots));
      for (const g of side.goalies || []) {
        const stats = [[g.against,'SA'],[g.saves,'SV'],[g.goals,'GA']].filter(([v]) => Number.isInteger(v))
          .map(([v,label]) => v + ' ' + label);
        if (Number.isInteger(g.saves) && g.against > 0 && g.saves <= g.against) stats.push((g.saves / g.against).toFixed(3) + ' SV%');
        if (stats.length) detail.append(node('small', name + ' · ' + g.name + ' · ' + stats.join(' · ')));
      }
    }
  }).catch(() => {});
  return row;
}
function gameSection(title) {
  const group = node('div', '', 'game-section'), content = node('div');
  content.append(node('p','Loading…')); group.append(node('h4',title),content);
  return {group,content};
}
function teamWidget(registration) {
  const section = node('div','','team-widget');
  const source = new URL('https://gamesheetstats.com/seasons/' + registration.season + '/ticker');
  source.searchParams.set('filter[team]', registration.team);
  const games = new URL(source.href.replace('/ticker?', '/games?'));
  const frame = node('iframe');
  frame.title = registration.name + ' · ' + registration.event + ' schedule and results';
  frame.loading = 'lazy';
  frame.src = source.href;
  section.append(link(registration.event + ' · Open team schedule and box scores ↗', games.href), frame);
  return section;
}
function favoriteCard(favorite, showActions = true) {
  const card = node('article','','favorite-card');
  const first = favorite.registrations[0];
  const header = node('div','','card-head'), identity = node('div','','identity');
  identity.append(node('h3',favorite.name), node('p',favorite.registrations.map(r => r.event).join(' · ')));
  header.append(identity);
  if (showActions) {
    const controls = node('div','','actions');
    controls.append(action('All Games', () => select(first)), action('Edit…', () => {
      select(first); byId('save').focus();
    }));
    header.append(controls);
  }
  const upcoming = gameSection('Next scheduled game'), recent = gameSection('Recent finals');
  if (showActions) card.append(header);
  card.append(upcoming.group,recent.group);
  Promise.allSettled(favorite.registrations.map(r => data('/api/team/' + r.season + '/' + r.team))).then(results => {
    const boards = results.filter(r => r.status === 'fulfilled' && Array.isArray(r.value?.finals)).map(r => r.value);
    const next = boards.map(b => b.next).filter(Boolean).sort((a,b) =>
      Number(b.state === 'live')-Number(a.state === 'live') || Date.parse(a.time)-Date.parse(b.time))[0];
    const finals = [...new Map(boards.flatMap(b => b.finals).map(g => [g.season+'/'+g.id,g])).values()]
      .sort((a,b) => Date.parse(b.time)-Date.parse(a.time)).slice(0,3);
    const missing = favorite.registrations.filter((_,i) =>
      results[i].status !== 'fulfilled' || !Array.isArray(results[i].value?.finals));
    if (!boards.length) {
      upcoming.group.hidden = true;
      recent.content.replaceChildren(node('p','Open the official box score for published shots and goalie stats.'));
      if (showActions) for (const registration of missing) recent.content.append(teamWidget(registration));
      return;
    }
    upcoming.content.replaceChildren(next ? gameLine(next,false) : node('p','No upcoming game listed.'));
    recent.content.replaceChildren(...(finals.length ? finals.map(g => gameLine(g,true)) :
      [node('p','No completed games listed.')]));
    if (showActions) for (const registration of missing) recent.content.append(teamWidget(registration));
  });
  return card;
}
function showFinder(adding) {
  byId('finder').hidden = false;
  byId('finder-title').textContent = adding ? 'Add Favorite' : 'Find Scores';
  byId('team-search').focus();
}
byId('find').addEventListener('click', () => showFinder(false));
byId('add').addEventListener('click', () => showFinder(true));
byId('first-favorite').addEventListener('click', () => showFinder(true));
byId('close-finder').addEventListener('click', () => { byId('finder').hidden = true; byId('find').focus(); });
byId('back-home').addEventListener('click', () => {
  history.replaceState(null,'','/scores'); select(null,false);
});
byId('reload').addEventListener('click', () => location.reload());

function groupFor(r) {
  return r && favorites.find(f => f.registrations.some(item => idOf(item) === idOf(r)));
}

function renderFavorites() {
  const owner = groupFor(selected);
  byId('favorites').hidden = Boolean(selected) || !favorites.length;
  byId('empty').hidden = Boolean(selected) || Boolean(favorites.length);
  byId('favorite-list').replaceChildren(...(selected ? [] : favorites.map(f => favoriteCard(f))));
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
  byId('finder').hidden = true;
  byId('empty').hidden = Boolean(r);
  byId('selection').hidden = !r;
  byId('save-status').textContent = '';
  if (!r) byId('games').removeAttribute('src');
  if (r) {
    byId('team-summary').replaceChildren(favoriteCard({name: r.name, registrations:[r]}, false));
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
if (stored) select(stored, false);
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
