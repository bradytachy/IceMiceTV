import {createServer} from 'node:http';
import {serve} from './worker.mjs';
import {env} from './test-assets.mjs';

// Loopback only. This preview makes no upstream requests, and demonstration data
// is injected only here, never by the deployed Worker.
const demo = process.argv.includes('--demo');
const portArg = process.argv.find(arg => arg.startsWith('--port='));
const port = portArg ? Number(portArg.slice(7)) : 8742;
if (!Number.isInteger(port) || port < 0 || port > 65535) throw Error('Invalid preview port');
const registrations = [
  {season: 81001, team: 91001, name: 'Preview Harbor', division: 'U12 A', event: 'Preview Winter League'},
  {season: 81002, team: 91002, name: 'Preview Pines', division: 'U14 B', event: 'Preview Winter Cup'},
];
const seed = `<script>if (!sessionStorage.getItem('icemicetv.preview-seeded')) {
  const key = 'icemicetv.web.score-teams.v1';
  if (!localStorage.getItem(key)) localStorage.setItem(key, ${JSON.stringify(JSON.stringify(registrations.map((r, i) => ({
    name: r.name + ' ' + r.division, registrations: [r], ...(i === 1 && {clubScheduleURL: 'https://example.org/team/81002/games'}),
  }))))});
  sessionStorage.setItem('icemicetv.preview-seeded', '1');
}</script>`;
const offlineNote = '<p style="padding:6px 12px;margin:0;background:#e8eff1;color:#10243a">Local preview · Real bundled team directory · Live feeds disabled</p>';
const demoNote = '<p style="padding:6px 12px;margin:0;background:#e8eff1;color:#10243a">Local demo · Scores and schedules for the preview teams are synthetic · Team finder uses the bundled directory</p>';

const iso = days => new Date(Date.now() + days * 86400000).toISOString();
function previewFeed(rawURL) {
  if (!demo) throw Error('Preview upstream disabled');
  const url = new URL(rawURL);
  const game = url.pathname.match(/^\/api\/unified-games\/(\d+)$/);
  const registration = game && registrations.find(r => r.season === Number(game[1]) && r.team === Number(url.searchParams.get('team')));
  if (registration) {
    const row = (id, days, away, a, b) => ({gameId: registration.team * 10 + id, timeStampZulu: iso(days),
      status: days > 0 ? 'scheduled' : 'final', location: '515 Fieldhouse', ...(days > 0 && {sheet: 'Court #1'}),
      visitor: {id: 42, title: away, goals: a, division: {title: registration.division}},
      home: {id: registration.team, title: registration.name, goals: b, division: {title: registration.division}}});
    return Response.json({data:[row(1,-1,'Preview Cedar',3,4), row(2,-2,'Preview Maple',0,2),
      row(3,-3,'Preview Spruce',4,1), row(4,2,'Preview Birch',null,null)]});
  }
  const box = url.pathname.match(/^\/api\/useBoxScore\/getGameStats\/(81001|81002)\/games\/(\d+)$/);
  if (box) {
    const variant = Number(box[2]) % 10;
    const visitor = {shotsOnGoal:{total:26, periods:[8,10,8]}};
    const home = {shotsOnGoal:{total:21, periods:[7,7,7]}, saves:23,
      roster:{goalies:[{name:'Goalie 1',stats:{saves:23, shotsAgainst:26, goalsAgainst:3,
        minutes:'36:00', decision:'W', on:'12:00 1ST', off:'00:00 3RD'}}]}};
    if (variant === 1) return Response.json({visitor, home});
    if (variant === 2) return Response.json({visitor:{}, home:{}});
    if (box[1] === '81001') return new Response('', {status:503});
    return Response.json({visitor:{},home:{roster:{goalies:[{name:'Goalie 2',stats:{minutes:'12:00'}},
      {name:'Goalie 3',stats:{minutes:'24:00',decision:'L'}}]}}});
  }
  throw Error('Preview upstream disabled');
}

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url, `http://127.0.0.1:${server.address().port}`);
    const response = await serve(new Request(url, {method:req.method}), env, previewFeed, null);
    res.writeHead(response.status, Object.fromEntries(response.headers));
    if (req.method === 'GET' && ['/', '/watch', '/scores'].includes(url.pathname) && response.ok) {
      const html = await response.text();
      const content = demo ? html.replace(/(<body\b[^>]*>)/i, '$1' + seed) : html;
      res.end(content.replace(/<\/header>/i, '$&' + (demo ? demoNote : offlineNote)));
    } else res.end(Buffer.from(await response.arrayBuffer()));
  } catch {
    if (!res.headersSent) res.writeHead(500, {'Content-Type':'text/plain; charset=utf-8'});
    res.end('Local preview could not load this request.');
  }
});
server.listen(port, '127.0.0.1', () => console.log(`IceMiceTV ${demo ? 'fixture' : 'offline'} preview: http://127.0.0.1:${server.address().port}/`));