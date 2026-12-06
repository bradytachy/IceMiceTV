const byId = id => document.getElementById(id);
const storageKey = 'icemicetv.web.score-teams.v1';
const positive = value => Number.isSafeInteger(value) && value > 0;
const valid = r => r && positive(r.season) && positive(r.team) &&
  [r.name, r.division, r.event].every(value => typeof value === 'string');
const idOf = r => r.season + '/' + r.team;
const label = r => [r.name, r.division].filter(Boolean).join(' · ');
const normal = value => value.normalize('NFKD').replace(/\p{Mark}/gu, '').toLowerCase();
const aliases = new Map([['peewee','12u'], ['peewees','12u'], ['squirt','10u'], ['squirts','10u']]);
const grade = word => /^(?:aaa|aa|a[12]?|b[12]?|c[12]?)$/.test(word?.replace(/^\d+/, '') || '');
const age = word => /^(?:[4-9]|1\d|2[0-4])u$/.test(word);
function terms(value) {
  return (normal(value).replace(/\bpee[^\p{L}\p{N}]+wee(s?)\b/gu, 'peewee$1').match(/[\p{L}\p{N}]+/gu) || [])
    .flatMap(word => {
      if (aliases.has(word)) return [aliases.get(word)];
      const match = word.match(/^(?:u(\d{1,2})|(\d{1,2})u)(.*)$/);
      const level = match && (match[1] || match[2]) + 'u';
      return level && age(level) && (!match[3] || grade(match[3])) ? [level, ...[match[3]].filter(Boolean)] : [word];
    });
}
function gradesAt(level, words) {
  const result = new Set();
  words.forEach((word, index) => {
    if (word !== level || !grade(words[index + 1])) return;
    for (const next of words.slice(index + 1)) {
      if (grade(next)) result.add(next.replace(/^\d+/, ''));
      else if (!['wi','mn','and','or'].includes(next)) break;
    }
  });
  return result;
}
function rankRegistration(item, query, knownNames) {
  const {teamWords, divisionWords, eventWords} = item;
  const levels = [...new Set(query.filter(age))];
  let words = query;
  let weight = 0;
  if (levels.length === 1) {
    const level = levels[0], index = query.indexOf(level);
    const tier = grade(query[index + 1]) ? query[index + 1].replace(/^\d+/, '') : '';
    words = query.filter((_, i) => i !== index && (!tier || i !== index + 1));
    const explicitAge = teamWords.includes(level) || divisionWords.includes(level);
    if (!explicitAge) {
      if (words.length || !eventWords.includes(level) || tier && !gradesAt(level,eventWords).has(tier)) return -1;
      return 0; // A division-only search may also browse competitions; put explicit divisions first.
    }
    weight += 10;
    if (tier) {
      const official = new Set([...gradesAt(level,teamWords), ...gradesAt(level,divisionWords)]);
      if (!official.size && divisionWords.length === 1 && grade(divisionWords[0])) official.add(divisionWords[0].replace(/^\d+/, ''));
      if (official.size) {
        if (!official.has(tier)) return -1;
        weight += 10;
      } else {
        const fromTitle = gradesAt(level,eventWords);
        if (fromTitle.size !== 1 || !fromTitle.has(tier)) return -1;
        weight += 4;
      }
    }
  }
  for (const word of words) {
    if (teamWords.includes(word)) weight += 20;
    else if (word.length > 1 && teamWords.some(token => token.startsWith(word))) weight += 10;
    else if (levels.length === 1 && !grade(word) && !divisionWords.includes(word) &&
        knownNames.has(word)) return -1;
    else if (divisionWords.includes(word)) weight += 5;
    else if (eventWords.includes(word) || word.length > 1 && eventWords.some(token => token.startsWith(word))) weight += 1;
    else return -1;
  }
  return weight;
}
let favorites = [];
try {
  const stored = JSON.parse(localStorage.getItem(storageKey) || '[]');
  if (Array.isArray(stored)) favorites = stored.filter(f => typeof f?.name === 'string' &&
    Array.isArray(f.registrations) && f.registrations.length && f.registrations.every(valid));
} catch { /* The scoreboard also works with storage disabled. */ }
let directory = [];
let knownNames = new Set();
let selected;
let loaded = false;
let directoryError = false;
let linking;
let resultLimit = 24;
let catalogDate = '';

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
  const words = terms(byId('team-search').value);
  const results = words.length ? directory.map(item => ({r:item.r, rank:rankRegistration(item,words,knownNames)}))
    .filter(item => item.rank >= 0).sort((a,b) => b.rank - a.rank || a.r.name.localeCompare(b.r.name) || a.r.event.localeCompare(b.r.event)) : [];
  const snapshot = catalogDate ? ' · Directory snapshot: ' + catalogDate : '';
  byId('lookup-status').textContent = directoryError ? 'Team directory unavailable. You can still open a saved team or search GameSheet.' :
    !loaded ? 'Loading the team directory…' : !words.length ? 'Search by team, division or competition' + snapshot :
    results.length ? `${Math.min(resultLimit, results.length)} of ${results.length} matching registrations` + snapshot : 'No matching registrations in this snapshot. Try the official directory or enter a team link.';
  byId('matches').replaceChildren(...results.slice(0, resultLimit).map(({r}) =>
    teamButton(label(r), r.event, () => { select(r); byId('save').focus(); }, selected && idOf(selected) === idOf(r))));
  byId('more-matches').hidden = results.length <= resultLimit;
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
  // This validates an outbound link, not a list of hosts authorized for server fetching.
  const raw = text(value);
  if (raw.length > 1024) return '';
  const match = raw.match(/^https:\/\/([a-z0-9.-]+)(?::443)?\/team\/([1-9][0-9]*)(?:\/games)?\/?$/i);
  if (!match) return '';
  const host = match[1].toLowerCase(), labels = host.split('.'), suffix = labels.at(-1);
  if (host.length > 253 || labels.length < 2 || !/^[a-z]{2,}$/.test(suffix) ||
      ['local','localhost','internal','test','invalid','onion'].includes(suffix) ||
      !labels.every(label => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))) return '';
  return `https://${host}/team/${match[2]}/games`;
}
function clubTimeZone(value) {
  const zone = text(value);
  if (zone.length > 100 || !/^(?:UTC|[a-z_]+(?:\/[a-z0-9_+\-]+)+)$/i.test(zone)) return '';
  try { return new Intl.DateTimeFormat('en', {timeZone:zone}).resolvedOptions().timeZone; }
  catch { return ''; }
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

function gameLine(game, final, division, favorite, competition) {
  const row = node('div', '', 'game-row');
  const detail = node('div');
  const result = node('div', '', 'game-result');
  const opponent = game.favoriteSide === 'home' ? game.away : game.favoriteSide === 'away' ? game.home : '';
  const score = final ? game.away + ' ' + game.awayGoals + ' – ' + game.homeGoals + ' ' + game.home :
    (game.state === 'live' ? 'Live · ' : '') + (opponent ? 'vs. ' + opponent : game.away + ' at ' + game.home);
  const date = Date.parse(game.time), divisions = [...new Set([game.awayDivision, game.homeDivision].filter(Boolean))];
  const time = Number.isFinite(date) ? new Date(date).toLocaleString(undefined, {dateStyle:'medium', timeStyle:'short'}) : 'Time TBD';
  detail.append(node('strong', score), node('small', [final && (divisions.join(', ') || division), time, final && competition,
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
const tickerKey = 'icemicetv.web.score-tickers.v1';
let tickerPreferences = {};
try { tickerPreferences = JSON.parse(localStorage.getItem(tickerKey)) || {}; } catch {}
if (typeof tickerPreferences !== 'object' || Array.isArray(tickerPreferences)) tickerPreferences = {};
function teamTicker(favorite) {
  const identity = globalThis.IceMiceRinkResolver.identity(favorite);
  const saved = tickerPreferences[identity];
  const registrations = favorite.registrations;
  let registration = registrations.find(r => idOf(r) === saved?.registration) || registrations[0];
  let expanded = saved?.expanded === true;
  let interacted = typeof saved?.expanded === 'boolean';
  const section = node('section','','team-widget');
  section.setAttribute('aria-label','Official GameSheet score ticker for ' + favorite.name);
  const controls = node('div','','ticker-controls');
  const body = node('div','','ticker-frame');
  const status = node('small','','ticker-status'); status.setAttribute('role','status');
  const label = node('label','Ticker competition ');
  const selector = node('select');
  const official = link('Official schedule and box scores ↗', '');
  const retry = action('Retry ticker', () => loadFrame());
  const toggle = action('', () => { interacted = true; expanded = !expanded; save(); update(); });
  const frameURL = page => {
    const url = new URL('https://gamesheetstats.com/seasons/' + registration.season + '/' + page);
    url.searchParams.set('filter[team]',registration.team);
    return url.href;
  };
  function save() {
    tickerPreferences[identity] = {expanded, registration:idOf(registration)};
    try { localStorage.setItem(tickerKey,JSON.stringify(tickerPreferences)); } catch {}
  }
  function loadFrame() {
    if (!expanded) return;
    const frame = node('iframe');
    frame.title = registration.name + ' · ' + registration.event + ' official GameSheet score ticker';
    frame.loading = 'lazy';
    frame.referrerPolicy = 'strict-origin-when-cross-origin';
    frame.addEventListener('error', () => {
      if (body.children[0] === frame) status.textContent = 'Ticker unavailable. Retry or open the official schedule.';
    });
    // A cross-origin iframe load event cannot verify its contents or HTTP status.
    status.textContent = 'If the ticker does not load, retry or open the official schedule.';
    frame.src = frameURL('ticker');
    body.replaceChildren(frame);
  }
  function update() {
    toggle.textContent = expanded ? 'Hide score ticker' : 'Show score ticker';
    toggle.setAttribute('aria-expanded',String(expanded));
    official.href = frameURL('games');
    label.hidden = !expanded || registrations.length < 2;
    body.hidden = retry.hidden = status.hidden = !expanded;
    if (expanded) loadFrame();
    else body.replaceChildren();
  }
  selector.replaceChildren(...registrations.map(r => new Option(r.event + (r.division ? ' · ' + r.division : ''),
    idOf(r),false,idOf(r) === idOf(registration))));
  selector.addEventListener('change', () => {
    const choice = registrations.find(r => idOf(r) === selector.value);
    if (choice) { registration = choice; save(); update(); }
  });
  label.append(selector); controls.append(toggle,label,official,retry); section.append(controls,body,status);
  update();
  return {section, showIfMissing(missing) {
    if (interacted || expanded) return;
    const fallback = missing[0];
    if (fallback && !saved?.registration) {
      registration = fallback;
      selector.value = idOf(fallback);
    }
    expanded = true; update();
  }};
}
function favoriteCard(favorite, showActions = true) {
  const card = node('article','','favorite-card');
  const first = favorite.registrations[0];
  const header = node('div','','card-head'), identity = node('div','','identity');
  identity.append(node('h3',favorite.name));
  if (first.division && !normal(favorite.name).includes(normal(first.division))) identity.append(node('p',first.division));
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
        byId('club-time-zone').value = clubTimeZone(favorite.clubTimeZone);
        byId('favorite-name').focus();
      }));
    header.append(controls);
  }
  const upcoming = gameSection('Next scheduled game'), recent = gameSection('Recent finals');
  if (showActions) card.append(header);
  card.append(upcoming.group,recent.group);
  const ticker = showActions ? teamTicker(favorite) : null;
  if (ticker) card.append(ticker.section);
  Promise.allSettled(favorite.registrations.map(r => data('/api/team/' + r.season + '/' + r.team))).then(results => {
    const boards = results.filter(r => r.status === 'fulfilled' && Array.isArray(r.value?.finals)).map(r => r.value);
    const {game:next, conflict} = globalThis.IceMiceRinkResolver.nextFixture(boards.map(b => b.next));
    const finals = [...new Map(boards.flatMap(b => b.finals).map(g => [g.season+'/'+g.id,g])).values()]
      .sort((a,b) => Date.parse(b.time)-Date.parse(a.time)).slice(0,3);
    const missing = favorite.registrations.filter((_,i) =>
      results[i].status !== 'fulfilled' || !Array.isArray(results[i].value?.finals));
    upcoming.content.replaceChildren(conflict ? node('p','The schedules list different games at the same time.') : next ? gameLine(next,false,undefined,favorite) :
      node('p',missing.length ? 'Schedule unavailable. Check the official schedule or try Reload.' : 'No upcoming game listed.'));
    recent.content.replaceChildren(...(finals.length ? finals.map(g => {
      const registration = favorite.registrations.find(r => r.season === g.season);
      return gameLine(g,true,registration?.division,favorite,registration?.event);
    }) :
      [node('p',missing.length ? 'Finals unavailable here. Open GameSheet or try Reload.' : 'No completed games listed.')]));
    if (boards.length && missing.length) recent.content.append(node('p','One or more linked competitions could not be loaded.'));
    if (missing.length) {
      if (!boards.length) recent.content.append(node('p','Detailed statistics unavailable. Use the official GameSheet links.'));
      ticker?.showIfMissing(missing);
    }
  });
  return card;
}
function showFinder(adding) {
  byId('finder').hidden = false;
  byId('finder-title').textContent = linking ? 'Link competition to ' + linking.name : adding ? 'Add Favorite' : 'Find Scores';
  byId('manual-team').reset();
  byId('manual-entry').open = false;
  byId('manual-status').textContent = '';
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

byId('team-search').addEventListener('input', () => { resultLimit = 24; renderSearch(); });
byId('more-matches').addEventListener('click', () => {
  const firstNew = resultLimit;
  resultLimit += 24;
  renderSearch();
  byId('matches').children[firstNew]?.focus();
});

function manualRegistration(value) {
  const raw = value.trim();
  if (raw.length > 1024 || !/^https:\/\/(?:www\.|next\.)?gamesheetstats\.com(?::443)?\/seasons\/[1-9]\d{0,8}\/(?:teams\/[1-9]\d{0,9}(?:\/[a-z-]+)?|games|schedule)\/?(?:\?[^#\s\\]*)?$/i.test(raw)) return null;
  const url = new URL(raw);
  const [, , season, kind, team] = url.pathname.split('/');
  const filters = url.searchParams.getAll('filter[team]');
  const id = kind === 'teams' ? team : filters.length === 1 ? filters[0] : '';
  return /^(?:[1-9]\d{0,9})$/.test(id || '') ? {season:Number(season), team:Number(id)} : null;
}
byId('manual-team').addEventListener('submit', event => {
  event.preventDefault();
  const id = manualRegistration(byId('manual-link').value);
  if (!id) {
    byId('manual-status').textContent = 'Enter a public GameSheet team link or a season games link filtered to one team.';
    return;
  }
  const known = favorites.flatMap(f => f.registrations).find(r => idOf(r) === idOf(id)) || directory.find(({r}) => idOf(r) === idOf(id))?.r;
  const name = text(byId('manual-name').value), division = text(byId('manual-division').value), competition = text(byId('manual-competition').value);
  if (!known && (!name || [name,division,competition].some(v => v.length > 120 || /[\u0000-\u001f\u007f]/.test(v)))) {
    byId('manual-status').textContent = 'Enter a team name and optional division and competition for this registration.';
    return;
  }
  select(known || {...id, name, division, event:competition || 'GameSheet season ' + id.season});
  byId('save').focus();
});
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
  const rawZone = byId('club-time-zone').value.trim(), zone = clubTimeZone(rawZone);
  if (!favorite || !name || name.length > 120 || (raw && !club)) {
    byId('edit-status').textContent = 'Enter a team name and, optionally, a public HTTPS Crossbar team games link.';
    return;
  }
  if (club && rawZone && !zone) {
    byId('edit-status').textContent = 'Enter a valid club time zone, such as America/Chicago, or leave it blank.';
    return;
  }
  favorite.name = name;
  if (club) favorite.clubScheduleURL = club;
  else delete favorite.clubScheduleURL;
  if (club && zone) favorite.clubTimeZone = zone;
  else delete favorite.clubTimeZone;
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
  const {events,date} = await response.json();
  catalogDate = /^\d{4}-\d{2}-\d{2}$/.test(date || '') ? date : '';
  const seen = new Set();
  const entries = [];
  for (const event of events) {
    for (const team of event.teams) {
      const r = {season: event.id, team: team.id, name: team.name, division: team.division || '', event: event.title};
      if (valid(r) && !seen.has(idOf(r))) {
        seen.add(idOf(r));
        entries.push({r, teamWords:terms(r.name), divisionWords:terms(r.division), eventWords:terms(r.event)});
      }
    }
  }
  directory = entries;
  knownNames = new Set(entries.flatMap(item => item.teamWords));
  loaded = true;
  if (!selected) {
    const result = directory.find(({r}) => idOf(r) === wanted);
    if (result) select(result.r, false);
  }
} catch { directoryError = true; }
renderSearch();
