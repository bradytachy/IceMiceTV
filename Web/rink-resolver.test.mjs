import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import './public/rink-resolver.js';

const {resolver,identity,nextFixture} = globalThis.IceMiceRinkResolver;
const bundled = await readFile(new URL('./public/bundled/v1.5.0/catalog.js', import.meta.url), 'utf8');
const {venues} = JSON.parse(bundled.trim().replace(/^const catalog = /, '').replace(/;$/, ''));
const resolve = resolver(venues);

test('resolves exact sheets and a verified alias against the bundled catalog', () => {
  const alias = resolve({location:'New Richmond Sports Center'});
  assert.ok(alias.preselected);
  assert.equal(alias.query,'New Richmond Youth Hockey Association');
  const exact = resolve({location:'Sun Prarie, WI',sheet:'Cardinal Rink'});
  assert.equal(exact.preselected,'1830');
  assert.equal(exact.query,'Sun Prairie Ice Arena · Rink A - Cardinal Rink');
  assert.equal(exact.venue,null);
  const options = resolve({location:'Sun Prairie'});
  assert.equal(options.preselected,null);
  assert.ok(options.venue);
  assert.deepEqual(options.ids.sort(),['1830','1831']);
  const unknown = resolve({location:'Sun Prairie Ice Arena',sheet:'Sheet 99'});
  assert.equal(unknown.preselected,null);
  assert.equal(unknown.venue,null);
  assert.equal(resolve({location:''}).query,'');
  assert.equal(resolve({location:'Sun Prairie Ice Arena',address:'Springfield, IL'}).preselected,null);
});

test('duplicate arena names need corroborating location and only live sheets can be confirmed as matches', () => {
  const surface = (id,modes='Live') => ({id,name:'Rink 1',sports:'Hockey',modes});
  const arena = (id,state,surfaces) => ({id,name:'Memorial Arena',city:'Springfield',state,address:'10 Maple St',surfaces});
  const lookup = resolver([arena(1,'Massachusetts',[surface(21,'VOD')]),arena(2,'Illinois',[surface(22)])]);
  assert.equal(lookup({location:'Memorial Arena'}).preselected,null);
  assert.deepEqual(lookup({location:'Memorial Arena',address:'10 Maple Street, Springfield, IL'}).ids,['22']);
  assert.equal(lookup({location:'Memorial Arena',address:'Springfield, IL'}).preselected,'22');
  assert.equal(lookup({location:'Memorial Arena',address:'Springfield, MA'}).preselected,null);
  assert.equal(lookup({location:'Other arena',address:'42 Maple Street, Springfield, IL'}).preselected,null);
});

test('saved sheet identity belongs to the favorite and stays stable when its first registration is removed', () => {
  const favorite = {name:'Same name',registrations:[{season:1,team:2},{season:1,team:3}]};
  const before = identity(favorite);
  favorite.rinkIdentity = before;
  favorite.registrations.shift();
  assert.equal(identity(favorite),before);
  assert.notEqual(identity({name:'Same name',registrations:[{season:1,team:4}]}),before);
});

test('published live games take precedence and conflicting simultaneous fixtures are flagged', () => {
  const game={state:'scheduled',time:'2026-12-06T21:00:00Z',away:'Away',home:'Home',location:'Example Arena'};
  assert.equal(nextFixture([game,{...game,away:'Other'}]).conflict,true);
  assert.equal(nextFixture([game,{...game,location:'Different Arena'}]).conflict,true);
  assert.equal(nextFixture([game,{...game,home:'Away',away:'Home'}]).conflict,false);
  assert.equal(nextFixture([game,{...game,state:'live'}]).game.state,'live');
  assert.deepEqual(nextFixture([null,{...game,state:'final'}]),{game:null,conflict:false});
});