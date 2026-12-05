'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const script = fs.readFileSync(path.join(__dirname, '../Resources/gamesheet.js'), 'utf8');

function fixture({origin = 'https://watch.livebarn.com', widget = true, dialog = false,
                  covered = false, visible = true, routeChange = false, responds = true} = {}) {
  const location = new URL(origin + '/en/video/860/live');
  let clicks = 0, panelOpen = false;
  function node() {
    return {
      getClientRects: () => [{}],
      getBoundingClientRect: () => ({top: 0, bottom: 40, left: 10, right: 80}),
      closest: () => null,
    };
  }
  const panel = node(), player = node(), button = node(), buttonLabel = node();
  button.contains = element => element === buttonLabel;
  button.getClientRects = () => visible ? [{}] : [];
  button.click = () => { clicks++; };
  player.querySelector = selector => selector === 'video' ? node() : null;
  player.querySelectorAll = selector => selector === '#showGameInfo' && widget ? [button] : [];
  const context = vm.createContext({
    document: {
      querySelectorAll(selector) {
        if (selector === '[class*="gameSheetDetails__"]') return panelOpen ? [panel] : [];
        if (selector === 'section[class*="videoLayers__"]') return [player];
        return dialog ? [node()] : [];
      },
      elementFromPoint: () => covered ? node() : buttonLabel
    },
    location, innerWidth: 600, innerHeight: 400,
    getComputedStyle: () => ({visibility: 'visible', display: 'block', opacity: '1'}),
    setTimeout: callback => queueMicrotask(() => {
      if (routeChange) location.pathname = '/en/video/1614/live';
      else if (responds && clicks) panelOpen = true;
      callback();
    })
  });
  vm.runInContext(script, context);
  return {open: context.iceMiceTVOpenGameSheet, clicks: () => clicks};
}

(async () => {
  const rink = fixture();
  assert.deepEqual(await Promise.all([rink.open(860), rink.open(860)]), ['opened', 'opened']);
  assert.equal(await rink.open(860), 'open');
  assert.equal(rink.clicks(), 1);
  for (const [setup, expected] of [
    [{widget: false}, 'unavailable'], [{visible: false}, 'unavailable'],
    [{dialog: true}, 'blocked'], [{covered: true}, 'blocked']
  ]) {
    const rink = fixture(setup);
    assert.equal(await rink.open(860), expected);
    assert.equal(rink.clicks(), 0);
  }
  const swapped = fixture();
  for (const id of [undefined, 1614, '860', 0]) assert.equal(await swapped.open(id), 'stale');
  assert.equal(swapped.clicks(), 0);
  assert.equal(await fixture({routeChange: true}).open(860), 'stale');
  assert.equal(await fixture({responds: false}).open(860), 'unconfirmed');
  assert.equal(fixture({origin:'https://example.test'}).open, undefined);
  console.log('PASS · GameSheet opens once on the selected rink, preserves access dialogs, and reports missing controls or a changed route.');
})().catch(error => { console.error(error); process.exitCode = 1; });
