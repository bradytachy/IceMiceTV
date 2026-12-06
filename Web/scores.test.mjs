import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const script = await readFile(new URL('./public/scores.js', import.meta.url), 'utf8');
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
  trigger(name) { this.events[name]({target: this}); }
}
async function browser({search = '', data = events, storage = new Map()} = {}) {
  const elements = new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(match => [match[1], new Element()]));
  const get = name => { assert.ok(elements.has(name), name); return elements.get(name); };
  const recorded = [];
  await vm.runInNewContext('(async () => {' + script + '\n})()', {
    document: {body: {dataset: {directory: '/r/v1.5.0/teams.json'}}, getElementById: get, createElement: () => new Element()},
    Option: class { constructor(text, value, unused, selected) { Object.assign(this, {text, value, selected}); } },
    fetch: async () => data ? Response.json({events: data}) : new Response('', {status: 503}),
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
});
