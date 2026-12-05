'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const base = path.resolve(__dirname, '../Resources');
const app = fs.readFileSync(path.join(base, 'web/app.js'), 'utf8');

class Element {
  constructor(tag) {
    this.tag = tag;
    this.children = [];
    this.handlers = {};
    this.value = '';
    this.textContent = '';
  }
  add(node) { this.children.push(node); }
  append(...nodes) { this.children.push(...nodes); }
  setAttribute(name, value) { this[name] = value; }
  addEventListener(event, fn) { this.handlers[event] = fn; }
  trigger(event) { this.handlers[event](); }
  replaceChildren(...nodes) { this.children = nodes; }
  get childElementCount() { return this.children.length; }
  focus() {}
  scrollIntoView() {}
}
function all(node) { return [node, ...node.children.flatMap(all)]; }
function guide({protocol = 'file:', mac = false, catalog = null, saved = []} = {}) {
  const ids = {}, requests = [], opened = [], writes = [];
  const element = id => ids[id] ||= new Element(id);
  const context = vm.createContext({
    window: {open: (...args) => opened.push(args), iceMiceTVSavedFavorites: saved},
    document: {getElementById: element, createElement: tag => new Element(tag)},
    location: {protocol, href: ''},
    Option: class extends Element {
      constructor(text, value) { super('option'); this.textContent = text; this.value = value; }
    },
    localStorage: {getItem: () => null, setItem: (key, value) => writes.push([key, value])}, Intl, Date,
    fetch: async (url, init) => {
      requests.push({url, init});
      return {ok: true, json: async () => ({mac})};
    }
  });
  if (catalog) context.catalog = catalog;
  else vm.runInContext(fs.readFileSync(path.join(base, 'data/catalog.js'), 'utf8'), context);
  vm.runInContext(app, context);
  function input(id, value) {
    element(id).value = value;
    element(id).trigger(id === 'query' ? 'input' : 'change');
  }
  function expand(index = 0) {
    const card = element('list').children[index];
    const details = all(card).find(node => node.tag === 'details');
    details.open = true;
    details.trigger('toggle');
    return all(card);
  }
  return {context, element, input, expand, requests, opened, writes};
}

const venue = (id, name, city, state, country, sport, surface = 'Main') => ({
  id, name, city, state, country, status: 'Active', surfaces: [{id, name: surface, sports: sport, modes: 'Live'}]
});
const venues = [
  venue(1, 'Club des Patineurs', 'Montréal', 'Québec', 'Canada', 'Hockey, Skating', 'Sud'),
  venue(2, 'Field House', 'New York', 'New York', 'USA', 'Soccer', 'Field 1'),
  ...Array.from({length: 50}, (_, i) => venue(10 + i, 'Venue ' + i, '', '', 'USA', 'Hockey')),
  {id: 99, name: 'Unassigned', surfaces: []}
];
const fixture = guide({catalog: {venues, date: '2026-01-01'}});
const {element, input} = fixture;
assert.equal(element('list').childElementCount, 24);
assert.equal(element('summary').textContent, '53 venues · 52 surfaces');
assert(!all(element('list')).some(node => node.textContent === 'Play on rink A'));
element('next').onclick();
assert.match(element('count').textContent, /25–48 of 53/);
element('next').onclick();
assert.equal(element('next').disabled, true);
assert.equal(element('list').childElementCount, 5);
element('previous').onclick();
assert.match(element('count').textContent, /25–48 of 53/);
input('country', 'Canada');
assert.equal(element('list').childElementCount, 1);
assert.deepEqual(element('region').children.map(node => node.value), ['', 'Québec']);
input('region', 'Québec');
input('country', 'USA');
assert.equal(element('region').value, '');
input('sport', 'Soccer');
assert.equal(element('list').childElementCount, 1);
assert(all(element('list')).some(node => node.textContent === 'Field House'));
input('sport', '');
input('country', '');
input('query', 'cdp');
assert.equal(element('list').childElementCount, 1);
input('query', 'sud montreal');
assert.equal(element('list').childElementCount, 1);
const expanded = fixture.expand();
expanded.find(node => node.className === 'fav').onclick();
assert.equal(fixture.writes.at(-1)[1], '[1]');
element('saved').checked = true;
element('saved').trigger('change');
input('query', '');
assert.equal(element('list').childElementCount, 1);
all(element('list')).find(node => node.className === 'fav').onclick();
assert.match(element('count').textContent, /No venues/);
console.log('PASS · World filters, accent-insensitive search, favorites, paging and lazy surface controls.');

async function actualGuide() {
  const local = guide();
  local.input('query', 'Angered Arena');
  assert.equal(local.element('list').childElementCount, 1);
  const nodes = local.expand();
  assert(!nodes.some(node => node.href?.startsWith('https://watch.livebarn.com/')));
  for (const [index, label] of ['A', 'B'].entries()) {
    await nodes.find(node => node.textContent === 'Play on rink ' + label).onclick();
    assert.equal(local.context.location.href, 'icemicetv://screen/' + (index + 1) + '/1951');
  }
  const rows = JSON.parse(fs.readFileSync(path.join(base, 'surfaces.json'), 'utf8'));
  assert(rows.some(s => s.id === 1951 && s.label.includes('Angered Arena')));

  const paired = guide({protocol: 'http:', mac: true});
  const standalone = guide({protocol: 'http:'});
  for (const dashboard of [paired, standalone]) dashboard.input('query', 'Angered Arena');
  assert(paired.expand().find(node => node.textContent === 'Play on rink B').disabled);
  await new Promise(resolve => setImmediate(resolve));
  const pairedNodes = paired.expand();
  assert(!pairedNodes.some(node => node.href?.startsWith('https://watch.livebarn.com/')));
  await pairedNodes.find(node => node.textContent === 'Play on rink B').onclick();
  assert.equal(paired.requests.at(-1).url, '/screen/2/1951');
  assert.equal(paired.requests.at(-1).init.method, 'POST');
  assert.equal(paired.opened.length, 0);
  const browserNodes = standalone.expand();
  const liveURL = 'https://watch.livebarn.com/en/video/1951/live';
  assert(browserNodes.some(node => node.href === liveURL));
  await browserNodes.find(node => node.textContent === 'Open window A').onclick();
  assert.equal(standalone.opened[0][0], liveURL);
  console.log('PASS · A Swedish arena is selectable on either Mac pane and both browser dashboard modes route correctly.');
}
actualGuide().catch(error => { console.error(error); process.exitCode = 1; });
