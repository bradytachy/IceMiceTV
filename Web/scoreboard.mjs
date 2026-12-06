const host = 'https://gamesheetstats.com';
const integer = value => /^(0|[1-9]\d*)$/.test(String(value)) && Number.isSafeInteger(Number(value)) ? Number(value) : null;
const publishedText = value => typeof value === 'string' && value.trim() && !/^(?:[-–—]+|n\/a|not available|unknown)$/i.test(value.trim()) ? value.trim() : '';
const clock = value => /^(?:\d+:)?\d{1,3}:[0-5]\d(?:\s+(?:[1-4](?:ST|ND|RD|TH)|OT))?$/i.test(publishedText(value)) ? value.trim() : '';

async function publicJSON(url, fetchPublic, ttl) {
  const response = await fetchPublic(url.href, {headers: {Accept: 'application/json', 'User-Agent': 'IceMiceTV-Web'},
    redirect: 'error', signal: AbortSignal.timeout(7500),
    cf: {cacheEverything: true, cacheTtlByStatus: {'200-299': ttl, '400-599': 0}}});
  if (!response.ok) throw Error('GameSheet unavailable');
  return response.json();
}
function gameRow(row, season, team) {
  const id = integer(row.gameId ?? row.id);
  if (!id || ![row.visitor?.id, row.home?.id].some(value => integer(value) === team) ||
      !row.visitor?.title || !row.home?.title || !Number.isFinite(Date.parse(row.timeStampZulu))) return null;
  const state = String(row.status).toLowerCase().replace(/[^a-z]/g,'');
  const final = ['final','finalot','finalso','completed'].includes(state);
  const live = ['live','inprogress'].includes(state);
  if (!final && !live && !['upcoming','scheduled'].includes(state)) return null;
  const awayGoals = integer(row.visitor.goals), homeGoals = integer(row.home.goals);
  if (final && (awayGoals === null || homeGoals === null)) return null;
  return {season, id, state: final ? 'final' : live ? 'live' : 'scheduled', time: row.timeStampZulu,
    location: typeof row.location === 'string' ? row.location : '', away: row.visitor.title, home: row.home.title,
    sheet: publishedText(row.sheet), address: publishedText(row.address), awayDivision: publishedText(row.visitor.division?.title),
    homeDivision: publishedText(row.home.division?.title), favoriteSide: integer(row.visitor.id) === team ? 'away' : 'home',
    awayGoals, homeGoals};
}
async function teamBoard(season, team, fetchPublic) {
  const now = Date.now();
  async function page(past) {
    const url = new URL('/api/unified-games/' + season, host);
    const day = new Date(now + (past ? 1 : -1) * 86400000).toISOString().slice(0,10);
    url.search = new URLSearchParams({team: String(team), order: past ? 'desc' : 'asc',
      [past ? 'dateEnd' : 'dateStart']: day, limit: '100', offset: '0'});
    const body = await publicJSON(url, fetchPublic, 120);
    if (body?.status === 'error' || !Array.isArray(body?.data)) throw Error('Incomplete games response');
    return body.data.map(row => gameRow(row, season, team)).filter(Boolean);
  }
  const rows = (await Promise.all([page(true),page(false)])).flat();
  const games = [...new Map(rows.map(g => [g.id,g])).values()];
  const finals = games.filter(g => g.state === 'final').sort((a,b) => Date.parse(b.time)-Date.parse(a.time)).slice(0,3);
  const next = games.filter(g => g.state === 'live' || g.state === 'scheduled' && Date.parse(g.time) >= now)
    .sort((a,b) => Number(b.state === 'live')-Number(a.state === 'live') || Date.parse(a.time)-Date.parse(b.time))[0] || null;
  return {next, finals};
}
function shooting(side) {
  if (!side || typeof side !== 'object') return null;
  const raw = side.shotsOnGoal ?? side.shots;
  const shots = integer(typeof raw === 'object' && raw ? raw.total : raw);
  const roster = side.roster?.goalies;
  const goalies = (Array.isArray(roster) ? roster : []).flatMap(player => {
    if (!player || typeof player !== 'object') return [];
    const stats = player.stats || player;
    const saves = integer(stats.saves), against = integer(stats.shotsAgainst), goals = integer(stats.goalsAgainst);
    const name = publishedText(player.name) || [player.firstName, player.lastName].map(publishedText).filter(Boolean).join(' ');
    const minutes = clock(stats.minutes ?? stats.timeOnIce) || integer(stats.minutes);
    const decision = publishedText(stats.decision);
    const on = clock(stats.on), off = clock(stats.off), shutouts = integer(stats.shutouts);
    if ([saves, against, goals, minutes, shutouts].every(v => v === null) && !decision && !on && !off) return [];
    return [{name: name || 'Goalie', saves, against, goals, ...(minutes !== null && {minutes}),
      ...(decision && {decision}), ...(on && {on}), ...(off && {off}), ...(shutouts !== null && {shutouts})}];
  });
  const rawPeriods = raw?.periods;
  const periods = Array.isArray(rawPeriods) ? rawPeriods.map(integer) : [];
  const saves = integer(side.saves);
  return {shots: shots === 0 && integer(side.goals) > 0 ? null : shots, goalies,
    ...(saves !== null && {saves}), ...(periods.length && periods.some(v => v !== null) && {periods})};
}
export async function scoreboardAPI(kind, season, id, fetchPublic) {
  try {
    let data;
    if (kind === 'team') data = await teamBoard(season,id,fetchPublic);
    else {
      const url = new URL('/api/useBoxScore/getGameStats/' + season + '/games/' + id, host);
      const result = await publicJSON(url,fetchPublic,1800);
      const box = result.data || result;
      if (!box.visitor || !box.home) throw Error('Incomplete box score');
      data = {away: shooting(box.visitor), home: shooting(box.home)};
    }
    return Response.json(data, {headers:{'Cache-Control':'public, max-age=' + (kind === 'team' ? 60 : 900)}});
  } catch { return Response.json({error:'GameSheet data unavailable'}, {status:503,headers:{'Cache-Control':'no-store'}}); }
}
