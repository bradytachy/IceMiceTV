'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const script = fs.readFileSync(path.join(__dirname, '../Resources/web/scores-results.js'), 'utf8');

// The desktop table and responsive card fixtures use the same public DOM contract.
class Element {
  constructor(tag, children, attrs = {}) {
    this.nodeType = 1;
    this.tagName = tag.toUpperCase();
    this.attrs = attrs;
    this.childNodes = children.map(node => typeof node === 'string' ? {nodeType: 3, textContent: node} : node);
    this.children = this.childNodes.filter(node => node.nodeType === 1);
    for (const child of this.children) child.parentElement = this;
  }
  get childElementCount() { return this.children.length; }
  get textContent() { return this.childNodes.map(node => node.textContent).join(''); }
  getAttribute(key) { return this.attrs[key] ?? null; }
  querySelectorAll(selector) {
    const result = this.children.flatMap(node => [node, ...node.querySelectorAll('*')]);
    if (selector === '*') return result;
    assert.equal(selector, 'a[href]');
    return result.filter(node => node.tagName === 'A' && node.attrs.href);
  }
}
const el = (tag, ...children) => new Element(tag, children);
const field = (label, ...children) => new Element('div', children, {'data-label': label});
const link = (label, url) => new Element('a', [label], {href: url});
const team = (name, division) => el('td', el('span', name), el('small', division));
const columns = (...names) => el('tr', ...names.map(name => el('th', name)));
const heading = title => el('h2', title);
const date = 'Dec 5, 2026';
function reader(rows, href = 'https://gamesheetstats.com/seasons/17096/games') {
  const window = {}, document = {body: el('body', ...rows)};
  vm.runInNewContext(script, {window, document, location: new URL(href), URL});
  const api = window.iceMiceTVScores;
  return api && ((...args) => JSON.parse(JSON.stringify(api.extract(...args))));
}

// Transcribed from the Sun Prairie Groundhog Games Completed Games screenshot.
const fixture = [
  ['SHAW', 0, 7, 'Sun Prairie', 'Pee Wee'],
  ['Sheboygan', 3, 9, 'Fond du Lac', 'Pee Wee'],
  ['Onalaska', 2, 3, 'Sheboygan', 'Squirt'],
  ['Dubuque', 3, 6, 'SHAW', 'Pee Wee']
];
const sourceRows = fixture.map(([away, a, h, home, level]) =>
  el('tr', el('td', date), team(away, level), el('td', el('span', String(a)), '-', el('span', String(h))), team(home, level)));
const extract = reader([heading('COMPLETED GAMES'), el('table', el('thead', columns('Date ↑', 'Visitor', '', 'Home')), el('tbody', ...sourceRows))]);
const snapshot = extract(fixture.flatMap(([away, , , home]) => [away, home]));
assert.equal(snapshot.ready, true);
assert.equal(snapshot.matched, 4);
assert.deepEqual(snapshot.games, fixture.map(([away, awayScore, homeScore, home, division]) =>
  ({away, home, awayScore, homeScore, awayDivision: division, homeDivision: division, date, url: ''})));
assert.deepEqual(extract(' s.h.a.w ', 'PeeWee').games.map(g => [g.away, g.home]), [['SHAW', 'Sun Prairie'], ['Dubuque', 'SHAW']]);
assert.deepEqual(extract('Sheboygan', 'Squirt').games.map(g => g.away), ['Onalaska']);
assert.deepEqual(extract('Sheboygan', 'Pee Wee').games.map(g => g.home), ['Fond du Lac']);
assert.equal(extract('SHA').matched, 0);
assert.equal(extract(['unrelated', 'Fond du Lac']).matched, 1);
assert.equal(extract([]).matched, 0);

const section = heading('Completed Games');
const shortHead = columns('Date', 'Visitor', 'Home');
const split = el('tr', el('td', date), team('Mont-Réal', ''), el('td', '0'), el('td', '1'), team('Home Club', ''));
const short = el('tr', el('td', date), team('Mont-Réal', ''), el('td', '2–0'), team('Home Club', ''));
const embedded = el('tr', el('td', date), el('td', 'Mont-Réal (14U)', el('span', '4')), el('td', el('span', '5'), 'Home Club (14U)'));
const more = reader([section, shortHead, split, short, embedded, heading('Upcoming Games'),
  shortHead, el('tr', el('td', date), team('Mont-Réal', ''), el('td', '0-0'), team('Home Club', ''))]);
assert.deepEqual(more('Montreal').games.map(g => [g.awayScore, g.homeScore]), [[0, 1], [2, 0], [4, 5]]);
assert.equal(more('Montreal', '14U').matched, 1);
const combinedName = reader([section, shortHead,
  el('tr', el('td', date), el('td', 'Mont-Réal 14U'), el('td', '4-5'), el('td', 'Home Club 14U'))]);
assert.equal(combinedName('Montreal', '14U').matched, 1);
assert.equal(combinedName('Montreal', '12U').matched, 0);

const duplicate = () => el('tr', el('td', date), team('Club A', ''), el('td', '1–0'), team('Club B', ''));
const responsive = reader([heading('Completed Games'), shortHead, duplicate(), duplicate(),
  new Element('div', [duplicate(), duplicate()], {'aria-hidden': 'true'})]);
assert.equal(responsive('Club A').matched, 2); // Identical visible rematches survive. Hidden mobile rows don't double the count.
assert.deepEqual(responsive('Another club'), {ready: true, confirmedEmpty: true, matched: 0, games: []});

function card(day, status, url, pair = '2–1') {
  return el('article', field('Date', day), field('Status', status), field('Visitor', 'Club A'),
    field('Score / Time', pair), field('Home', 'Club B'), field('', link('Game', url)));
}
const base = 'https://gamesheetstats.com/seasons/17096/games/';
const cards = Array.from({length: 9}, (_, i) => card('Dec ' + (i + 1) + ', 2026', 'FINAL', base + (i + 100)));
cards.push(cards[8], card(date, 'In Progress', base + 52), card(date, 'Cancelled', base + 53),
  card(date, 'Scheduled', base + 54), card(date, 'FINAL', base + 55, '7:30'),
  card(date, 'FINAL', 'https://example.com/seasons/17096/games/56'));
const list = reader([heading('All Games'), ...cards])('Club A');
assert.equal(list.matched, 10); // Nine unique public game links plus one final without a public link.
assert.equal(list.games.length, 5);
assert.deepEqual(list.games.slice(0, 3).map(g => g.url), [base + 108, base + 107, base + 106]);
assert.equal(reader([card(date, 'FINAL OT', 'https://example.com/seasons/17096/games/15')])('Club A').games[0].url, '');
assert.equal(reader([section, card(date, 'LIVE', base + 101)])('Club B').matched, 0);
assert.equal(reader([heading('All Games'), shortHead, short])('Montreal').matched, 0);
assert.equal(reader([heading('Loading')])('Club B').ready, false);
assert.equal(reader([heading('Completed Games'), shortHead])('Club B').ready, false);
assert.equal(reader([heading('Completed Games'), shortHead, el('div', 'Unknown row layout')])('Club B').ready, false);
assert.deepEqual(reader([el('div', 'No games found.')])('Club B'), {ready: true, confirmedEmpty: true, matched: 0, games: []});
const filteredURL = 'https://gamesheetstats.com/seasons/17096/games?filter%5Bstatus%5D=completed';
assert.equal(reader([shortHead, short], filteredURL)('Montreal').matched, 1);
assert.equal(reader([heading('Upcoming Games'), shortHead, short], filteredURL)('Montreal').matched, 0);
assert.equal(reader([], 'https://gamesheetstats.com.example.test'), undefined);
console.log('PASS · GameSheet final scores, exact team and division matches, status, dates and official game links.');
