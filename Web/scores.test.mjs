import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const script = await readFile(new URL('./public/scores.js', import.meta.url), 'utf8');
const resolver = await readFile(new URL('./public/rink-resolver.js', import.meta.url), 'utf8');
const html = await readFile(new URL('./public/scores.html', import.meta.url), 'utf8');
const events = [{id: 17096, title: 'Sun Prairie', teams: [{name: 'SHAW', division: 'Pee Wee', id: 604602}]},
  {id: 16881, title: 'New Richmond', teams: [{name: 'SHAW', division: 'Squirt B', id: 602127}]}];
class Element {
  constructor() { this.children = []; this.events = {}; this.value = ''; this.hidden = false; }
  append(...items) { this.children.push(...items); }
  replaceChildren(...items) { this.children = items; this.value = items.find(item => item.selected)?.value ?? items[0]?.value ?? ''; }
  focus() {}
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
  await vm.runInNewContext(resolver + '\n(async () => {' + script + '\n})()', {
    document: {body: {dataset: {directory: '/r/v1.5.0/teams.json'}}, getElementById: get, createElement: () => new Element()},
    Option: class { constructor(text, value, unused, selected) { Object.assign(this, {text, value, selected}); } },
    fetch: async path => path.startsWith('/api/') && scores ? scores(path) :
      data ? Response.json({events: data}) : new Response('', {status: 503}),
    localStorage: {getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value)},
    location: {search}, history: {replaceState: (a, b, url) => recorded.push(url)}, URL, URLSearchParams,
  });
  return {get, recorded};
}
test('search, open a box-score widget, deliberately group two registrations, switch and restore', async () => {
  const storage = new Map();
  const {get, recorded} = await browser({storage});
  get('team-search').value = 'shaw';
  get('team-search').trigger('input');
  assert.equal(get('matches').children.length, 2);
  get('matches').children[0].trigger('click');
  assert.equal(new URL(get('games').src).searchParams.get('filter[team]'), '604602');
  get('save').trigger('click');
  get('matches').children[1].trigger('click');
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
  assert.match(words(get('favorite-list')), /Renamed preview team Club schedule/);
  assert.equal(JSON.parse(storage.get('icemicetv.web.score-teams.v1'))[0].clubScheduleURL,'https://example.org/team/2/games');
});
