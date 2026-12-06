import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const script = await readFile(new URL('./public/scores.js', import.meta.url), 'utf8');
const resolver = await readFile(new URL('./public/rink-resolver.js', import.meta.url), 'utf8');
const html = await readFile(new URL('./public/scores.html', import.meta.url), 'utf8');
const events = [{id: 17096, title: 'Sun Prairie', teams: [{name: 'SHAW', division: 'Pee Wee', id: 604602}]},
  {id: 16881, title: 'New Richmond', teams: [{name: 'SHAW', division: 'Squirt B', id: 602127}]}];
const bundle = JSON.parse(await readFile(new URL('./public/bundled/v1.5.0/teams.json', import.meta.url), 'utf8'));
class Element {
  constructor() { this.children = []; this.events = {}; this.value = ''; this.hidden = false; }
  append(...items) { this.children.push(...items); }
  replaceChildren(...items) { this.children = items; this.value = items.find(item => item.selected)?.value ?? items[0]?.value ?? ''; }
  focus() {}
  reset() {}
  removeAttribute(key) { delete this[key]; }
  setAttribute(key, value) { this[key] = value; }
  getAttribute(key) { return this[key] || null; }
  addEventListener(name, fn) { this.events[name] = fn; }
  trigger(name) { this.events[name]({target: this, preventDefault() {}}); }
}
async function browser({search = '', data = events, storage = new Map(), scores} = {}) {
  const elements = new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(match => [match[1], new Element()]));
  const get = name => { assert.ok(elements.has(name), name); return elements.get(name); };
  const recorded = [];
  const fetched = [];
  await vm.runInNewContext(resolver + '\n(async () => {' + script + '\n})()', {
    document: {body: {dataset: {directory: '/r/v1.5.0/teams.json'}}, getElementById: get, createElement: () => new Element()},
    Option: class extends Element { constructor(text, value, unused, selected) { super(); Object.assign(this, {text, value, selected}); } },
    fetch: async path => {
      fetched.push(path);
      return path.startsWith('/api/') && scores ? scores(path) :
        data ? Response.json({events: data}) : new Response('', {status: 503});
    },
    localStorage: {getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value)},
    location: {search}, history: {replaceState: (a, b, url) => recorded.push(url)}, URL, URLSearchParams,
  });
  return {get, recorded, fetched};
}
test('search, open a box-score widget, deliberately group two registrations, switch and restore', async () => {
  const storage = new Map();
  const {get, recorded} = await browser({storage});
  get('team-search').value = 'shaw';
  get('team-search').trigger('input');
  assert.equal(get('matches').children.length, 2);
  get('matches').children.find(row => row.textContent.includes('Pee Wee')).trigger('click');
  assert.equal(new URL(get('games').src).searchParams.get('filter[team]'), '604602');
  get('save').trigger('click');
  get('matches').children.find(row => row.textContent.includes('Squirt B')).trigger('click');
  get('save-to').value = '0';
  get('save').trigger('click');
  assert.equal(get('favorites').hidden, true);
  assert.equal(get('competition-list').children.length, 2);
  get('competition-list').value = '17096/604602';
  get('competition-list').trigger('change');
  assert.equal(recorded.at(-1), '/scores?season=17096&team=604602');
  const restored = await browser({search: '?season=16881&team=602127', data: null, storage});
  assert.match(restored.get('games').src, /^https:\/\/gamesheetstats.com\/seasons\/16881\/games/);
  assert.equal(restored.get('competition-list').children.length, 2);
  restored.get('save').trigger('click');
  restored.get('back-home').trigger('click');
  assert.equal(restored.get('favorites').hidden, false);
  assert.equal(restored.get('favorite-list').children.length, 1);
});

test('the real bundled finder ranks SHAW registrations and exposes division results beyond the first page', async () => {
  const {get} = await browser({data:bundle.events});
  const search = q => { get('team-search').value = q; get('team-search').trigger('input'); };
  const rows = () => get('matches').children;
  const showAll = () => { while (!get('more-matches').hidden) get('more-matches').trigger('click'); };
  const match = (name, competition) => rows().find(r => r.textContent === name && r.children[0]?.textContent.includes(competition));
  search('sHaW');
  assert.ok(rows().slice(0,3).every(r => /^SHAW\b/.test(r.textContent)));
  assert.equal(rows().filter(r => /^SHAW\b/.test(r.textContent)).length,3);
  for (const query of ['SHAW Peewee A','SHAW Pee Wee A','shaw pee-wee a','Peewee A','Sun Prairie Groundhog']) {
    search(query); showAll();
    assert.ok(match('SHAW · Pee Wee','Groundhog Games'),query);
  }
  for (const query of ['SHAW Squirt B','Squirt B','SHAW 10UB','Squirt Joe Swanda']) {
    search(query); showAll();
    assert.ok(match('SHAW · Squirt B-WI, B2-MN','Swanda'),query);
  }
  search('SHAW Peewee C');
  assert.equal(match('SHAW · Pee Wee','Groundhog Games'),undefined);
  search('SHA');
  showAll();
  assert.ok(match('SHAW · Pee Wee','Groundhog Games'));
});

test('manual public team links work offline and can join or leave a favorite', async () => {
  const key = 'icemicetv.web.score-teams.v1';
  const storage = new Map();
  const {get,fetched} = await browser({storage,data:null});
  const enter = value => { get('manual-link').value = value; get('manual-team').trigger('submit'); };
  get('add').trigger('click');
  for (const bad of ['https://gamesheetstats.com.example/seasons/123/teams/789','https://person@gamesheetstats.com/seasons/123/teams/789',
    'http://gamesheetstats.com/seasons/123/teams/789','https://gamesheetstats.com/seasons/123/games?filter[team]=7,8',
    'https://gamesheetstats.com/seasons/123/games?filter[team]=7&filter[team]=8','https://gamesheetstats.com/seasons/123/games/789']) {
    enter(bad);
    assert.match(get('manual-status').textContent,/public GameSheet team link/);
  }
  enter('https://gamesheetstats.com/seasons/123/teams/789/preview');
  assert.match(get('manual-status').textContent,/Enter a team name/);
  get('manual-name').value = 'Example team'; get('manual-division').value = '12U A'; get('manual-competition').value = 'League season';
  enter('https://gamesheetstats.com/seasons/123/teams/789/preview');
  assert.equal(get('competition').textContent,'League season');
  get('save').trigger('click');
  get('link-competition').trigger('click');
  get('manual-name').value = 'Example team';
  get('manual-division').value = '12U A';
  get('manual-competition').value = 'Second competition';
  enter('https://next.gamesheetstats.com/seasons/345/games?filter%5Bteam%5D=678');
  assert.equal(get('save-to').value,'0');
  get('save').trigger('click');
  assert.deepEqual(JSON.parse(storage.get(key))[0].registrations.map(r => [r.season,r.team]),[[123,789],[345,678]]);
  get('save').trigger('click');
  assert.deepEqual(JSON.parse(storage.get(key))[0].registrations.map(r => r.team),[789]);
  const reloaded = await browser({search:'?season=123&team=789',storage,data:null});
  assert.equal(reloaded.get('team-name').textContent,'Example team · 12U A');
  reloaded.get('save').trigger('click');
  assert.deepEqual(JSON.parse(storage.get(key)),[]);
  assert.ok(fetched.every(path => path.startsWith('/')));
});

test('favorite card offers the team-filtered official ticker when the summary feed is unavailable', async () => {
  const storage = new Map();
  storage.set('icemicetv.web.score-teams.v1', JSON.stringify([{name:'SHAW', registrations:[
    {season:17096, team:604602, name:'SHAW', division:'Pee Wee', event:'Sun Prairie'}]}]));
  const {get} = await browser({storage,data:null});
  await new Promise(resolve => setImmediate(resolve));
  const url = node => (node.src || '').includes('/ticker?') ? node.src : node.children.map(url).find(Boolean);
  const frame = new URL(url(get('favorite-list')));
  assert.equal(frame.hostname,'gamesheetstats.com');
  assert.equal(frame.pathname,'/seasons/17096/ticker');
  assert.equal(frame.searchParams.get('filter[team]'),'604602');
  const words = element => [element.textContent, ...element.children.map(words)].filter(Boolean).join(' ');
  assert.match(words(get('favorite-list')), /Schedule unavailable.*Finals unavailable/);
});

test('ticker expansion and competition persist; collapse removes the single official frame', async () => {
  const storage = new Map([['icemicetv.web.score-teams.v1',JSON.stringify([{name:'Example',registrations:[
    {season:1,team:2,name:'Example',division:'U12',event:'First competition'},
    {season:3,team:4,name:'Example',division:'U12',event:'Second competition'}]}])]]);
  const open = data => browser({storage,data,scores:data ? async () => Response.json({next:null,finals:[]}) : undefined});
  const ticker = get => get('favorite-list').children[0].children.at(-1);
  const first = await open(events);
  const [controls,frame,status] = ticker(first.get).children;
  const [toggle,label,official,retry] = controls.children;
  assert.equal(toggle.textContent,'Show score ticker');
  assert.equal(frame.children.length,0);
  toggle.trigger('click');
  assert.equal(toggle.textContent,'Hide score ticker');
  assert.equal(frame.children.length,1);
  assert.match(frame.children[0].src,/\/seasons\/1\/ticker/);
  const selector = label.children[0];
  selector.value = '3/4'; selector.trigger('change');
  assert.equal(frame.children.length,1);
  assert.match(official.href,/\/seasons\/3\/games/);
  assert.equal(new URL(frame.children[0].src).searchParams.get('filter[team]'),'4');
  const old = frame.children[0];
  old.trigger('error');
  assert.match(status.textContent,/Ticker unavailable/);
  retry.trigger('click');
  assert.notEqual(frame.children[0],old);
  const restored = await open(events);
  assert.match(ticker(restored.get).children[1].children[0].src,/\/seasons\/3\/ticker/);
  ticker(restored.get).children[0].children[0].trigger('click');
  assert.equal(ticker(restored.get).children[1].children.length,0);
  const failed = await open(null);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(ticker(failed.get).children[1].children.length,0,'explicit collapse wins over fallback');
});

test('a partial feed keeps details and opens the unavailable competition as the default fallback', async () => {
  const storage = new Map([['icemicetv.web.score-teams.v1',JSON.stringify([{name:'Example',registrations:[
    {season:1,team:2,name:'Example',division:'U12',event:'First'},
    {season:3,team:4,name:'Example',division:'U12',event:'Second'}]}])]]);
  const {get} = await browser({storage,scores:async path => {
    if (path === '/api/team/3/4') return new Response('',{status:503});
    if (path === '/api/team/1/2') return Response.json({next:null,finals:[{season:1,id:99,time:'2026-12-02T20:00:00Z',
      away:'Example',home:'Visitor',favoriteSide:'away',awayGoals:1,homeGoals:0}]});
    return Response.json({away:{shots:3},home:{shots:2}});
  }});
  await new Promise(resolve => setImmediate(resolve));
  const card = get('favorite-list').children[0];
  const words = element => [element.textContent,...element.children.map(words)].filter(Boolean).join(' ');
  assert.match(words(card), /Example 1 – 0 Visitor.*Shots on goal.*One or more linked competitions/);
  assert.match(card.children.at(-1).children[1].children[0].src,/\/seasons\/3\/ticker/);
});

test('cards show divisions, separate goalie fields, real zero, missing and unavailable states', async () => {
  const storage = new Map([['icemicetv.web.score-teams.v1', JSON.stringify([{name:'Preview team',
    registrations:[{season:1,team:2,name:'Preview team',division:'U12',event:'Preview competition'}]}])]]);
  const base = {season:1,time:'2026-12-02T20:00:00Z',away:'Preview team',home:'Preview opponent',favoriteSide:'away',awayGoals:1,homeGoals:0};
  const {get} = await browser({storage,scores:async path => {
    if (path.startsWith('/api/team')) return Response.json({next:{...base,id:4,state:'scheduled',location:'Preview arena',sheet:'Sheet 2'},
      finals:[1,2,3].map(id => ({...base,id}))});
    if (path.endsWith('/1')) return Response.json({away:{shots:1,saves:2,periods:[1,0,0],goalies:[
      {name:'Goalie 1',against:2,saves:2,goals:0,minutes:'36:00',decision:'W',on:'12:00 1ST',off:'00:00 3RD'}]},home:{shots:2,periods:[1,1,0]}});
    if (path.endsWith('/2')) return Response.json({away:{shots:null},home:{shots:null}});
    return new Response('',{status:503});
  }});
  await new Promise(resolve => setImmediate(resolve));
  const words = element => [element.textContent, ...element.children.map(words)].filter(Boolean).join(' ');
  const card = get('favorite-list').children[0], output = words(card);
  const links = element => [element.href, ...element.children.flatMap(links)].filter(Boolean);
  const handoffs = links(card).filter(href => href.startsWith('/watch?')).map(href => new URL(href, 'https://example.test').searchParams);
  assert.deepEqual(handoffs.map(q => [q.get('pane'),q.get('rink'),q.get('sheet'),q.get('team')]),
    [['A','Preview arena','Sheet 2','1/2'],['B','Preview arena','Sheet 2','1/2']]);
  for (const value of ['Preview arena · Sheet 2','U12','Box score','Shots on goal · for 1 · against 2',
    'Team saves · 2 of 2 (100.0%)','Shots by period','Goals against 0','Minutes 36:00','Decision W',
    'On 12:00 1ST','Off 00:00 3RD','No shot or goalie stats were published','Shot and goalie stats unavailable']) {
    assert.ok(output.includes(value), value);
  }
  card.children[0].children[1].children.at(-1).trigger('click');
  get('favorite-name').value = 'Renamed preview team';
  get('club-schedule').value = 'https://example.org/team/2';
  get('edit-favorite').trigger('submit');
  assert.match(words(get('favorite-list')), /Renamed preview team U12 Club schedule/);
  assert.equal(JSON.parse(storage.get('icemicetv.web.score-teams.v1'))[0].clubScheduleURL,'https://example.org/team/2/games');
});

test('legacy club links survive; club time zone persists without fetching Crossbar', async () => {
  const key = 'icemicetv.web.score-teams.v1';
  const original = [{name:'Example team',clubScheduleURL:'https://club.example/team/42/games',registrations:[
    {season:1,team:2,name:'Example team',division:'U12',event:'Regular season'},
    {season:3,team:4,name:'Example team',division:'U12',event:'Tournament'}]}];
  const storage = new Map([[key, JSON.stringify(original)]]);
  const openEdit = get => get('favorite-list').children[0].children[0].children[1].children.at(-1).trigger('click');
  const {get, fetched} = await browser({storage,data:null});
  assert.equal(get('favorite-list').children[0].children[0].children[1].children[0].href,original[0].clubScheduleURL);
  openEdit(get);
  assert.equal(get('club-time-zone').value,'');
  assert.deepEqual(JSON.parse(storage.get(key)),original);
  get('club-time-zone').value = 'America/Not_A_Zone';
  get('edit-favorite').trigger('submit');
  assert.match(get('edit-status').textContent,/valid club time zone/);
  assert.deepEqual(JSON.parse(storage.get(key)),original);
  get('club-time-zone').value = 'America/Chicago';
  for (const invalid of ['http://club.example/team/42/games','https://account@club.example/team/42/games',
    'https://club.example:8443/team/42/games','https://127.0.0.1/team/42/games','https://[::1]/team/42/games',
    'https://host.internal/team/42/games','https://club.example/team/42/calendar',
    'https://club.example/team/42/games?token=not-a-real-secret','https://club.example/extra/../team/42/games',
    'https://club.example/team/42/games#calendar']) {
    get('club-schedule').value = invalid;
    get('edit-favorite').trigger('submit');
    assert.match(get('edit-status').textContent,/public HTTPS/);
    assert.deepEqual(JSON.parse(storage.get(key)),original);
  }
  get('club-schedule').value = 'https://CLUB.example:443/team/42/';
  get('edit-favorite').trigger('submit');
  assert.deepEqual(JSON.parse(storage.get(key)),[{...original[0],clubTimeZone:'America/Chicago'}]);
  const reloaded = await browser({storage,data:null});
  openEdit(reloaded.get);
  assert.equal(reloaded.get('club-time-zone').value,'America/Chicago');
  assert.equal(reloaded.get('club-schedule').value,original[0].clubScheduleURL);
  reloaded.get('club-schedule').value = '';
  reloaded.get('edit-favorite').trigger('submit');
  assert.deepEqual(JSON.parse(storage.get(key)),[{name:original[0].name,registrations:original[0].registrations}]);
  assert.ok([...fetched,...reloaded.fetched].every(path => /^\/(?:r|api\/team)\//.test(path)));
});
