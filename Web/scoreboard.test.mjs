import {test} from 'node:test';
import assert from 'node:assert/strict';
import {scoreboardAPI} from './scoreboard.mjs';
import {serve} from './worker.mjs';
import {env} from './test-assets.mjs';

test('Watch and Scores share native tab navigation and keep the release pinned',async () => {
  for (const path of ['/','/watch','/scores']) {
    const response = await serve(new Request('https://example.test'+path),env,() => Promise.reject(Error()),null);
    const html = await response.text();
    assert.ok(html.includes('href="'+path+'" aria-current="page"'));
    for (const other of ['/','/watch','/scores']) assert.ok(html.includes('href="'+other+'"'));
    assert.ok(html.includes('id="fullscreen"') && html.includes('/shell.js'));
    assert.equal(html.includes('id="layout"'), path === '/watch');
    if (path === '/watch') for(const value of ['Rink A','Rink B','Automatic','Side by Side','Stacked','/r/v1.6.0/catalog.js']) assert.ok(html.includes(value));
    if (path === '/scores') for(const id of ['add','find','reload','favorite-list','selection']) assert.ok(html.includes('id="'+id+'"'));
  }
});

test('box adapter keeps published periods, team saves, and separate goalie shifts', async () => {
  const box = {visitor:{shotsOnGoal:{total:3,periods:[0,1,2]},saves:0},home:{roster:{goalies:[
    {name:'Goalie 1',stats:{minutes:'20:00',decision:'W',on:'12:00 1ST',off:'04:00 2ND'}},
    {name:'Goalie 2',stats:{minutes:'16:00',goalsAgainst:0,shutouts:0}},
    {stats:{minutes:'—'}},
  ]}}};
  const data = await (await scoreboardAPI('box',1,2,async () => Response.json(box))).json();
  assert.deepEqual(data.away, {shots:3,periods:[0,1,2],saves:0,goalies:[]});
  assert.deepEqual(data.home.goalies, [
    {name:'Goalie 1',saves:null,against:null,goals:null,minutes:'20:00',decision:'W',on:'12:00 1ST',off:'04:00 2ND'},
    {name:'Goalie 2',saves:null,against:null,goals:0,minutes:'16:00',shutouts:0},
  ]);
});

test('team cards select real finals and the next game and ignore unrelated, duplicate and postponed games', async() => {
  const now = Date.now();
  const row = (id, delta, status, team = 92) => ({gameId:id, timeStampZulu:new Date(now+delta*86400000).toISOString(),
    visitor:{id:team,title:'SHAW',goals:2}, home:{id:13,title:'Visitor',goals:0}, status,location:'South Rink'});
  const rows = [row(10,-3,'final'),row(11,-1,'completed'),row(12,2,'scheduled'),row(13,1,'postponed'),
    row(14,1,'scheduled',190),row(15,1,'scheduled'),row(16,-2,'scheduled')];
  const fetchPublic = async url => {
    const u = new URL(url); assert.equal(u.hostname,'gamesheetstats.com'); assert.equal(u.searchParams.get('team'),'92');
    return Response.json({data:rows});
  };
  const b = await (await scoreboardAPI('team',59,92,fetchPublic)).json();
  assert.deepEqual(b.finals.map(r => r.id),[11,10]); assert.equal(b.next.id,15);assert.equal(b.finals[0].homeGoals,0);
});

test('provider errors and missing goalie measurements stay distinct from a recorded zero', async() => {
  const box = {visitor:{goals:3,shots:0,roster:{goalies:[{name:'Goalie',stats:{saves:0,shotsAgainst:2}},
    {name:'Unreported'}]}},home:{shotsOnGoal:{total:22}}};
  const b = await (await scoreboardAPI('box',1,2,async()=>Response.json({data:box}))).json();
  assert.equal(b.away.shots,null); assert.equal(b.home.shots,22);
  assert.deepEqual(b.away.goalies,[{name:'Goalie',saves:0,against:2,goals:null}]);
  const failed=await scoreboardAPI('team',1,2,async()=>new Response('',{status:403}));
  assert.equal(failed.status,503);
});

test('a valid empty schedule and a valid box without published stats are not outages', async () => {
  const team = await scoreboardAPI('team', 1, 2, async () => Response.json({data: []}));
  assert.equal(team.status, 200);
  assert.deepEqual(await team.json(), {next:null, finals:[]});

  const box = await scoreboardAPI('box', 1, 2, async () => Response.json({data:{visitor:{}, home:{}}}));
  assert.equal(box.status, 200);
  assert.deepEqual(await box.json(), {away:{shots:null,goalies:[]}, home:{shots:null,goalies:[]}});
});

test('transport errors, provider challenges, and invalid JSON or response envelopes are not empty data', async () => {
  const failures = [
    ['network', async () => { throw new TypeError('fetch failed'); }],
    ['challenge', async () => new Response('<html>Challenge</html>', {status:403,
      headers:{'Content-Type':'text/html','cf-mitigated':'challenge'}})],
    ['unexpected HTML', async () => new Response('<html>Maintenance</html>', {headers:{'Content-Type':'text/html'}})],
    ['invalid JSON', async () => new Response('{', {headers:{'Content-Type':'application/json'}})],
    ['unexpected envelope', async () => Response.json({message:'Unexpected body'})],
  ];
  for (const [label, fetchPublic] of failures) {
    for (const kind of ['team','box']) {
      const response = await scoreboardAPI(kind, 1, 2, fetchPublic);
      assert.equal(response.status, 503, `${label}: ${kind}`);
      assert.equal(response.headers.get('Cache-Control'), 'no-store');
      assert.deepEqual(await response.json(), {error:'GameSheet data unavailable'});
    }
  }
});

test('a demo query on the Worker does not enable loopback fixtures', async () => {
  const unavailable = async () => { throw Error('Offline test'); };
  const origin = 'https://example.test';
  const scores = await serve(new Request(origin + '/scores?demo=1'), env, unavailable, null);
  assert.equal(scores.status, 200);
  assert.doesNotMatch(await scores.text(), /icemicetv\.preview-seeded|Preview Harbor/);
  const team = await serve(new Request(origin + '/api/team/81001/91001?demo=1'), env, unavailable, null);
  assert.equal(team.status, 503);
  assert.deepEqual(await team.json(), {error:'GameSheet data unavailable'});
});
