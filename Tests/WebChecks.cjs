'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const resources = path.resolve(__dirname, '../Resources');
const monitorScript = fs.readFileSync(path.join(resources, 'player.js'), 'utf8');
const tick = () => new Promise(resolve => setImmediate(resolve));

function clock() {
  let now = 10000, tasks = [];
  function add(fn, ms, repeat = false) {
    tasks.push({ fn, at: now + ms, repeat, ms });
    return tasks.length;
  }
  return {
    Date: { now: () => now }, now: () => now,
    setTimeout: add, setInterval: (fn, ms) => add(fn, ms, true),
    async advance(ms) {
      const end = now + ms;
      while (tasks.length) {
        tasks.sort((a, b) => a.at - b.at);
        if (tasks[0].at > end) break;
        const task = tasks.shift();
        now = task.at;
        if (task.repeat) add(task.fn, task.ms, true);
        task.fn();
        await tick();
      }
      now = end;
      await tick();
    }
  };
}

async function checkWatchLoginCTA() {
  for (const scenario of ['allow','deny','route','removed']) {
    const location = new URL('https://watch.livebarn.com/en/video/860/live');
    const requests = [];
    let clicks = 0, reply;
    const button = {textContent:'Sign in to watch',isConnected:true,getClientRects:()=>[1],click:()=>{ clicks++; }};
    const context = vm.createContext({ URL, location, ...clock(),
      document:{querySelectorAll:sel=>sel.startsWith('main a') ? [button] : []},
      window:{webkit:{messageHandlers:{
        iceMiceTVMedia:{postMessage(){}},
        iceMiceTVSignIn:{postMessage(stage) { requests.push(stage); return new Promise(resolve=>{reply=resolve;}); }}
      }}}
    });
    vm.runInContext(monitorScript,context);
    assert.deepEqual(requests,['open']);
    assert.equal(clicks,0);
    if (scenario === 'route') location.pathname = '/en/video/1614/live';
    if (scenario === 'removed') button.isConnected = false;
    reply(scenario === 'deny' ? 'manual' : 'allow');
    await tick();
    assert.equal(clicks,scenario === 'allow' ? 1 : 0);
  }
}

async function checkMedia() {
  const timer = clock(), reports = [];
  const video = { currentTime:0, paused:false, ended:false, seeking:false, readyState:4,
    frames:0, getClientRects:() => [1], getVideoPlaybackQuality() { return {totalVideoFrames:this.frames}; } };
  const context = vm.createContext({URL, location:new URL('https://watch.livebarn.com/en/video/2517/live'),
    document:{querySelectorAll: sel => sel === 'video' ? [video] : []}, ...timer,
    window:{webkit:{messageHandlers:{iceMiceTVMedia:{postMessage:msg=>reports.push(msg)}}}}});
  vm.runInContext(monitorScript,context);
  video.currentTime = 1;
  await timer.advance(1000);
  assert(!reports.some(r => r.state === 'playing'), 'a changing clock alone is insufficient');
  video.currentTime = 2; video.frames = 30;
  await timer.advance(1000);
  assert(reports.some(r => r.state === 'playing' && r.surface === 2517));
  await timer.advance(5000);
  assert.equal(reports.at(-1).state,'buffering');
  video.paused = true;
  await timer.advance(1000);
  assert.equal(reports.at(-1).state, 'paused');
  video.error = {code: 3};
  await timer.advance(1000);
  assert.equal(reports.at(-1).state, 'error');
}

async function checkPlayerPresentation() {
  const timer = clock(), location = new URL('https://watch.livebarn.com/en/video/860/live');
  function element(parentElement = null) {
    const props = new Map();
    const style = {
      getPropertyValue: key => props.get(key)?.value || '',
      getPropertyPriority: key => props.get(key)?.priority || '',
      setProperty: (key, value, priority) => props.set(key, { value, priority }),
      removeProperty: key => props.delete(key)
    };
    const attributes = new Map();
    return { parentElement, style, textContent:'', getClientRects: () => [1],
      getAttribute: name => attributes.get(name) || null,
      setAttribute: (name, value) => attributes.set(name, value),
      closest: () => null, matches: () => false, querySelector: () => null, querySelectorAll: () => [],
      getBoundingClientRect: () => ({width: 160, height: 30}),
      contains(node) { while (node) { if (node === this) return true; node = node.parentElement; } return false; },
      remove() { this.parentElement = null; } };
  }
  const html = element(), wrapper = element(html), player = element(wrapper), prompt = element(html);
  const overlay = element(player);
  const gameSheet = element(overlay);
  const makeBrand = () => {
    const img = element(player);
    const head = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAY4AAAB0CAMAAAClpCWF';
    const tail = '9b+qfBT8d34ArdvwqbHaXdAAAAAASUVORK5CYII=';
    img.setAttribute('src', head.padEnd(5342 - tail.length,'A') + tail);
    img.style.setProperty('display', 'inline', '');
    return img;
  };
  const brand = makeBrand(), newBrand = makeBrand(), team = element(player), gameSheetIcon = element(gameSheet);
  team.setAttribute('src', brand.getAttribute('src').replace('qbHaXd','AAAAAA'));
  let directLogo = brand;
  const alertRegion = element(html);
  alertRegion.setAttribute('role', 'alert');
  const makeBar = () => {
    const bar = element(html);
    bar.matches = selector => selector.includes('.MuiAppBar-root');
    bar.style.setProperty('position','sticky','');
    bar.style.setProperty('z-index','4000','');
    return bar;
  };
  const firstBar = makeBar(), replacementBar = makeBar(), siteContentHeader = element(html);
  let bar = firstBar;
  let backdrop, gameSheetClicks = 0;
  gameSheet.click = () => { gameSheetClicks++; };
  player.before = el => { el.parentElement = wrapper; backdrop = el; };
  player.getBoundingClientRect = () => ({width: 730, height: 480});
  const audio = { muted: false }, spareCamera = { muted: true };
  let dialog = null, recognized = true;
  player.matches = () => recognized;
  player.querySelector = selector => selector === '#showGameInfo' ? gameSheet : null;
  player.querySelectorAll = selector => selector === ':scope > img[class*="styles-module_logo__"]' ? [directLogo, team] : [];
  wrapper.style.setProperty('transform','translateX(2px)','important');
  player.style.setProperty('height','320px','');
  const newVideo = () => ({
    ...element(player), currentTime: 0, videoWidth: 1920, videoHeight: 1080, frames: 0, readyState: 4,
    isConnected: true, paused: false, muted: true,
    closest: selector => selector === 'section' ? player : null,
    getVideoPlaybackQuality() { return { totalVideoFrames: this.frames }; },
    play() { this.paused = false; return Promise.resolve(); }, pause() { this.paused = true; }
  });
  let video = newVideo();
  const document = { documentElement: html, createElement: () => element(), querySelectorAll(sel) {
    if (sel === 'video') return [video];
    if (sel === 'audio, video') return [audio, video, spareCamera];
    if (sel.includes('header')) return [bar, siteContentHeader];
    return dialog ? [alertRegion, dialog] : [alertRegion];
  } };
  const reports = [];
  const context = vm.createContext({ location, document, ...timer,
    getComputedStyle: el => ({ getPropertyValue: el.style.getPropertyValue, visibility: 'visible',
      position: el.style.getPropertyValue('position') }),
    window: { webkit: { messageHandlers: { iceMiceTVMedia: { postMessage(msg) { reports.push(msg); } } } } } });
  vm.runInContext(monitorScript, context);
  const frame = async () => { video.currentTime++; video.frames += 30; await timer.advance(1000); };
  const position = () => player.style.getPropertyValue('position');

  context.iceMiceTVSetTheater(true);
  assert.equal(position(), '', 'the loading page stays accessible');
  await frame();
  assert.equal(position(), 'fixed');
  assert.equal(firstBar.style.getPropertyValue('display'),'none', 'the sticky masthead cannot paint above the picture');
  assert.equal(brand.style.getPropertyValue('display'),'none', 'the separate provider wordmark is hidden');
  assert.equal(team.style.getPropertyValue('display'),'');
  assert.equal(gameSheetIcon.style.getPropertyValue('display'),'');
  assert.equal(siteContentHeader.style.getPropertyValue('display'),'', 'ordinary headers outside the watch shell are untouched');
  assert.equal(reports.at(-1).aspect, 16/9);
  bar = replacementBar;
  directLogo = newBrand;
  await frame();
  assert.equal(replacementBar.style.getPropertyValue('display'), 'none', 'responsive masthead remounts are handled');
  assert.equal(newBrand.style.getPropertyValue('display'), 'none', 'replacement logo is hidden');
  newBrand.setAttribute('src', team.getAttribute('src'));
  await frame();
  assert.equal(newBrand.style.getPropertyValue('display'), 'inline', 'provider can reuse a logo element for other artwork');
  newBrand.setAttribute('src', brand.getAttribute('src'));
  await frame();
  assert.equal(player.style.getPropertyValue('height'), 'min(100vh, 56.25vw)');
  const widthLimit = Number(player.style.getPropertyValue('width').match(/, ([\d.]+)vh/)[1]) / 100;
  const heightLimit = Number(player.style.getPropertyValue('height').match(/, ([\d.]+)vw/)[1]) / 100;
  for (const [width, height] of [[1200, 480], [600, 1000]]) {
    const stageWidth = Math.min(width, height * widthLimit);
    const stageHeight = Math.min(height, width * heightLimit);
    assert(stageWidth <= width && stageHeight <= height && Math.abs(stageWidth / stageHeight - 16 / 9) < 1e-9);
  }
  assert.equal(player.style.getPropertyValue('margin-top'), 'auto');
  assert.equal(video.style.getPropertyValue('object-fit'), 'contain');
  assert.equal(backdrop.parentElement, wrapper);
  assert.equal(video.style.getPropertyValue('position'), '', 'the complete official player is presented');
  assert.equal(video.parentElement, player);
  assert.equal(overlay.parentElement, player);
  player.querySelector('#showGameInfo').click();
  assert.equal(gameSheet.parentElement.parentElement, player);
  assert.equal(gameSheet.style.getPropertyValue('visibility'), '');
  assert.equal(video.muted, true, 'default provider audio is untouched');
  assert.equal(wrapper.style.getPropertyValue('transform'), 'none');
  dialog = overlay; await frame();
  assert.equal(position(), 'fixed', 'player overlays remain in the fitted container');
  assert.equal(reports.at(-1).fitted, true);
  dialog = prompt; await frame();
  assert.equal(position(), '', 'external site dialogs take precedence');
  assert.equal(reports.at(-1).fitted, false, 'native badge must clear the reserved letterbox when a dialog appears');
  assert.equal(firstBar.style.getPropertyValue('display'), '');
  assert.equal(replacementBar.style.getPropertyValue('display'), '');
  assert.equal(brand.style.getPropertyValue('display'), 'inline');
  assert.equal(newBrand.style.getPropertyValue('display'), 'inline');
  assert.equal(backdrop.parentElement, null);
  assert.equal(player.querySelector('#showGameInfo'), gameSheet);
  player.querySelector('#showGameInfo').click();
  assert.equal(gameSheetClicks, 2, 'the same original GameSheet control works with and without presentation');
  assert.equal(player.style.getPropertyValue('height'), '320px');
  assert.equal(wrapper.style.getPropertyValue('transform'), 'translateX(2px)');
  assert.equal(wrapper.style.getPropertyPriority('transform'), 'important');
  dialog = null; await frame();
  assert.equal(position(), 'fixed');
  assert.equal(await context.iceMiceTVTogglePlayback(), true);
  await timer.advance(1000);
  assert.equal(video.paused, true);
  assert.equal(position(), 'fixed', 'an explicit pause preserves the framed scoreboard and camera');
  assert.equal(await context.iceMiceTVTogglePlayback(), true);
  await frame(); assert.equal(position(), 'fixed');
  await timer.advance(4500);
  assert.equal(position(), 'fixed', 'short stalls preserve the fitted player');
  await timer.advance(10000);
  assert.equal(position(), '', 'a prolonged stall restores the provider page');
  await frame();
  context.iceMiceTVSetMuted(true);
  assert.equal(audio.muted, true);
  video = newVideo(); video.muted = false;
  await frame(); assert.equal(video.muted, true, 'new camera honors the explicit mute');
  context.iceMiceTVSetMuted(false);
  assert.equal(video.muted, false); assert.equal(audio.muted, false);
  assert.equal(spareCamera.muted, true, 'alternate camera keeps its original mute');
  await frame();
  video.error = {code: 3}; await frame();
  assert.equal(position(), '', 'a failed feed exposes the provider page');
  assert.equal(await context.iceMiceTVTogglePlayback(), false);
  delete video.error;
  recognized = false; await frame();
  assert.equal(position(), '', 'unknown markup never hides the page');
  recognized = true; await frame();
  context.iceMiceTVSetTheater(false);
  assert.equal(position(), '');
  video.pause(); await timer.advance(1000);
  context.iceMiceTVSetTheater(true);
  assert.equal(position(), '', 'a fresh paused page remains accessible');
  await video.play(); await frame();
  assert.equal(position(), 'fixed');
  context.iceMiceTVSetTheater(true);
  location.pathname = '/en/login'; await timer.advance(1000);
  assert.equal(position(), '', 'same-document navigation releases player styling');
  assert.equal(await context.iceMiceTVTogglePlayback(), false);
}

(async () => {
  await checkWatchLoginCTA();
  await checkMedia();
  await checkPlayerPresentation();
  console.log('PASS · video verification requires presentation or decoded frames and an advancing clock, and detects a stall, pause or error');
  console.log('PASS · whole-player layout, provider dialogs and restoration, pane audio and explicit playback controls');
})().catch(e => { console.error(e); process.exitCode=1; });
