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
let linking;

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
function clubURL(value) {
  if (!text(value)) return '';
  try {
    const url = new URL(value);
    if (url.protocol === 'https:' && !url.username && !url.password && !url.port && !url.search && !url.hash &&
        /^\/team\/[1-9]\d*(?:\/games)?\/?$/.test(url.pathname)) {
      url.pathname = url.pathname.match(/^\/team\/\d+/)[0] + '/games';
      return url.href;
    }
  } catch {}
  return '';
}
const feeds = new Map();
function data(path) {
  if (!feeds.has(path)) feeds.set(path, fetch(path).then(r => {
    if (!r.ok) throw Error('GameSheet unavailable'); return r.json();
  }).catch(error => { feeds.delete(path); throw error; }));
  return feeds.get(path);
}
const count = n => Number.isSafeInteger(n) && n >= 0;
const text = v => typeof v === 'string' && v.trim() ? v.trim() : '';
const percent = (saves, against) => count(saves) && count(against) && against > 0 && saves <= against ?
  (100 * saves / against).toFixed(1) + '%' : '';

function goalieLines(box, game) {
  const lines = [];
  const keys = game.favoriteSide === 'home' ? ['home','away'] : ['away','home'];
  const shots = keys.flatMap((k, index) => count(box[k]?.shots) ?
    [(game.favoriteSide ? (index ? 'against ' : 'for ') : game[k] + ' ') + box[k].shots] : []);
  if (shots.length) lines.push('Shots on goal · ' + shots.join(' · '));
  for (const key of keys) {
    const side = box[key], against = box[key === 'home' ? 'away' : 'home']?.shots;
    if (count(side?.saves)) {
      const rate = percent(side.saves, against);
      lines.push('Team saves · ' + (game.favoriteSide === key ? '' : game[key] + ' · ') + side.saves + (rate ? ' of ' + against + ' (' + rate + ')' : ''));
    }
  }
  const [first, second] = keys.map(key => box[key]?.periods);
  if (Array.isArray(first) && Array.isArray(second) && first.length && first.length === second.length &&
      first.every(count) && second.every(count)) {
    lines.push('Shots by period (' + (game.favoriteSide ? 'for–against' : 'visitor–home') + ') · ' +
      first.map((shots, index) => `${['1ST','2ND','3RD','OT'][index] ?? 'OT' + (index - 2)} ${shots}–${second[index]}`).join(' · '));
  }
  for (const key of game.favoriteSide ? [game.favoriteSide] : keys) {
    const goalies = box[key]?.goalies;
    for (const g of Array.isArray(goalies) ? goalies : []) {
      const stats = [[g.against,'Shots faced'],[g.saves,'Saves'],[g.goals,'Goals against'],[g.shutouts,'Shutouts']]
        .filter(([value]) => count(value)).map(([value, label]) => label + ' ' + value);
      const rate = percent(g.saves, g.against);
      if (rate) stats.push('Save % ' + rate);
      for (const [value, label] of [[g.minutes,'Minutes'],[g.decision,'Decision'],[g.on,'On'],[g.off,'Off']]) {
        if (text(value) || count(value)) stats.push(label + ' ' + value);
      }
      if (stats.length) lines.push([game[key], text(g.name) || 'Goalie', ...stats].join(' · '));
    }
  }
  return lines;
}

function gameLine(game, final, division, favorite) {
  const row = node('div', '', 'game-row');
  const detail = node('div');
  const result = node('div', '', 'game-result');
  const opponent = game.favoriteSide === 'home' ? game.away : game.favoriteSide === 'away' ? game.home : '';
  const score = final ? game.away + ' ' + game.awayGoals + ' – ' + game.homeGoals + ' ' + game.home :
    (game.state === 'live' ? 'Live · ' : '') + (opponent ? 'vs. ' + opponent : game.away + ' at ' + game.home);
  const date = Date.parse(game.time), divisions = [...new Set([game.awayDivision, game.homeDivision].filter(Boolean))];
  const time = Number.isFinite(date) ? new Date(date).toLocaleString(undefined, {dateStyle:'medium', timeStyle:'short'}) : 'Time TBD';
  detail.append(node('strong', score), node('small', [final && (divisions.join(', ') || division), time,
    game.location || (!final && 'Rink TBD'), !final && game.sheet].filter(Boolean).join(' · ')));
  const official = link(final ? 'Box score' : 'View on GameSheet ↗',
    'https://gamesheetstats.com/seasons/' + game.season + '/games/' + game.id);
  official.className = 'ui-button';
  result.append(detail, official); row.append(result);
  if (!final) {
    const controls = node('div', '', 'find-rink');
    const identity = globalThis.IceMiceRinkResolver.identity;
    const id = identity(favorite);
    const team = favorites.some(f => identity(f) === id) ? id : '';
    for (const pane of ['A','B']) {
      const tune = node('a', 'Watch on Rink ' + pane);
      tune.href = '/watch?' + new URLSearchParams({pane, rink:game.location || '',
        ...(game.sheet && {sheet:game.sheet}), ...(game.address && {address:game.address}), ...(team && {team})});
      controls.append(tune);
    }
    detail.append(controls);
  }
  if (final) {
    const stats = node('div', 'Loading shot and goalie stats…', 'stat-lines'); row.append(stats);
    data('/api/box/' + game.season + '/' + game.id).then(box => {
      if (!box || (!box.away && !box.home)) throw Error('Box score unavailable');
      const lines = goalieLines(box, game);
      stats.replaceChildren(...(lines.length ? lines : ['No shot or goalie stats were published in this feed.'])
        .map(line => node('div', line)));
    }).catch(() => { stats.textContent = 'Shot and goalie stats unavailable. Open the box score to check.'; });
  }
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
  identity.append(node('h3',favorite.name));
  header.append(identity);
  if (showActions) {
    const controls = node('div','','actions');
    const club = clubURL(favorite.clubScheduleURL);
    if (club) {
      const schedule = link('Club schedule ↗', club); schedule.className = 'ui-button'; controls.append(schedule);
    }
    controls.append(action('Competitions…', () => { select(first); byId('competition-list').focus(); }),
      action('All Games', () => select(first)), action('Edit…', () => {
        select(first); byId('edit-favorite').hidden = false;
        byId('favorite-name').value = favorite.name;
        byId('club-schedule').value = club || '';
        byId('favorite-name').focus();
      }));
    header.append(controls);
  }
  const upcoming = gameSection('Next scheduled game'), recent = gameSection('Recent finals');
  if (showActions) card.append(header);
  card.append(upcoming.group,recent.group);
  Promise.allSettled(favorite.registrations.map(r => data('/api/team/' + r.season + '/' + r.team))).then(results => {
    const boards = results.filter(r => r.status === 'fulfilled' && Array.isArray(r.value?.finals)).map(r => r.value);
    const {game:next, conflict} = globalThis.IceMiceRinkResolver.nextFixture(boards.map(b => b.next));
    const finals = [...new Map(boards.flatMap(b => b.finals).map(g => [g.season+'/'+g.id,g])).values()]
      .sort((a,b) => Date.parse(b.time)-Date.parse(a.time)).slice(0,3);
    const missing = favorite.registrations.filter((_,i) =>
      results[i].status !== 'fulfilled' || !Array.isArray(results[i].value?.finals));
    upcoming.content.replaceChildren(conflict ? node('p','The schedules list different games at the same time.') : next ? gameLine(next,false,undefined,favorite) :
      node('p',missing.length ? 'Schedule unavailable. Check the official schedule or try Reload.' : 'No upcoming game listed.'));
    recent.content.replaceChildren(...(finals.length ? finals.map(g => gameLine(g,true,
      favorite.registrations.find(r => r.season === g.season)?.division)) :
      [node('p',missing.length ? 'Finals unavailable here. Open GameSheet or try Reload.' : 'No completed games listed.')]));
    if (boards.length && missing.length) recent.content.append(node('p','One or more linked competitions could not be loaded.'));
    if (showActions) for (const registration of missing) recent.content.append(teamWidget(registration));
  });
  return card;
}
function showFinder(adding) {
  byId('finder').hidden = false;
  byId('finder-title').textContent = linking ? 'Link competition to ' + linking.name : adding ? 'Add Favorite' : 'Find Scores';
  byId('team-search').focus();
}
byId('find').addEventListener('click', () => { linking = null; showFinder(false); });
byId('add').addEventListener('click', () => { linking = null; showFinder(true); });
byId('first-favorite').addEventListener('click', () => showFinder(true));
byId('close-finder').addEventListener('click', () => { linking = null; byId('finder').hidden = true; byId('find').focus(); });
byId('back-home').addEventListener('click', () => {
  linking = null;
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
  byId('competition-control').hidden = !owner;
  byId('link-competition').hidden = !owner;
  byId('competition-list').replaceChildren(...(owner?.registrations || []).map(r =>
    new Option(r.event + (r.division ? ' · ' + r.division : ''), idOf(r), false, idOf(r) === idOf(selected))));
  byId('save-control').hidden = Boolean(owner) || !favorites.length;
  byId('save-to').replaceChildren(new Option('New favorite', ''), ...favorites.map((f, i) => new Option(f.name, String(i))));
  if (!owner && linking && favorites.includes(linking)) byId('save-to').value = String(favorites.indexOf(linking));
  byId('save').textContent = owner ? 'Remove registration' : 'Save registration';
}

function select(r, updateUrl = true) {
  selected = r;
  byId('finder').hidden = true;
  byId('empty').hidden = Boolean(r);
  byId('selection').hidden = !r;
  byId('edit-favorite').hidden = true;
  byId('edit-status').textContent = '';
  byId('save-status').textContent = '';
  if (!r) byId('games').removeAttribute('src');
  if (r) {
    const owner = groupFor(r);
    byId('team-summary').replaceChildren(favoriteCard({name:r.name, registrations:[r],
      rinkIdentity:globalThis.IceMiceRinkResolver.identity(owner)}, false));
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
byId('link-competition').addEventListener('click', () => {
  linking = groupFor(selected); if (linking) showFinder(true);
});
byId('cancel-edit').addEventListener('click', () => {
  byId('edit-favorite').hidden = true; byId('competition-list').focus();
});
byId('edit-favorite').addEventListener('submit', event => {
  event.preventDefault();
  const favorite = groupFor(selected), name = byId('favorite-name').value.trim();
  const raw = byId('club-schedule').value.trim(), club = clubURL(raw);
  if (!favorite || !name || name.length > 120 || (raw && !club)) {
    byId('edit-status').textContent = 'Enter a team name and, optionally, a public HTTPS Crossbar team games link.';
    return;
  }
  favorite.name = name;
  if (club) favorite.clubScheduleURL = club;
  else delete favorite.clubScheduleURL;
  try { localStorage.setItem(storageKey, JSON.stringify(favorites)); }
  catch { byId('edit-status').textContent = 'Saved for this visit. Browser storage is unavailable.'; return; }
  linking = null;
  history.replaceState(null, '', '/scores'); select(null, false);
});
byId('competition-list').addEventListener('change', event => {
  const r = groupFor(selected)?.registrations.find(item => idOf(item) === event.target.value);
  if (r) select(r);
});
byId('save').addEventListener('click', () => {
  if (!selected) return;
  const owner = groupFor(selected);
  if (owner) {
    owner.rinkIdentity = globalThis.IceMiceRinkResolver.identity(owner);
    owner.registrations = owner.registrations.filter(r => idOf(r) !== idOf(selected));
    favorites = favorites.filter(f => f.registrations.length);
  } else {
    const target = byId('save-to').value;
    if (target !== '' && favorites[Number(target)]) favorites[Number(target)].registrations.push(selected);
    else {
      const favorite = {name:label(selected), registrations:[selected]};
      const identity = globalThis.IceMiceRinkResolver.identity;
      if (favorites.some(f => identity(f) === idOf(selected))) favorite.rinkIdentity = 'local-' + crypto.randomUUID();
      favorites.push(favorite);
    }
  }
  linking = null;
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
if (!selected && query.get('add') === '1') showFinder(true);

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
