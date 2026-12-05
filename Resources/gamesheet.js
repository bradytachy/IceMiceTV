// Open the official, rink-specific GameSheet panel from IceMiceTV's controls.
(() => {
  'use strict';
  if (location.origin !== 'https://watch.livebarn.com') return;

  const surface = () => Number(location.pathname.match(/^\/(?:[a-z]{2}\/)?video\/(\d+)\/live\/?$/)?.[1]) || 0;
  const details = '[class*="gameSheetDetails__"]';
  const layers = 'section[class*="videoLayers__"]';
  const frontDialogs = 'dialog[open], [role="dialog"], [role="alertdialog"], [aria-modal="true"], input[type="password"]';
  let opening;

  function visible(element) {
    if (!element.getClientRects().length || element.closest('[hidden], [inert], [aria-hidden="true"]')) return false;
    const style = getComputedStyle(element);
    return style.visibility === 'visible' && style.display !== 'none' && style.opacity !== '0';
  }

  function hasVisible(selector) {
    return [...document.querySelectorAll(selector)].some(visible);
  }

  async function open(expectedSurface) {
    if (!expectedSurface || surface() !== expectedSurface) return 'stale';
    if (hasVisible(details)) return 'open';
    if (hasVisible(frontDialogs)) return 'blocked';

    // The full scoreboard and compact widget both render #showGameInfo.
    // Resolve it afresh within this pane's actual player every time.
    const players = [...document.querySelectorAll(layers)].filter(player => visible(player) && player.querySelector('video'));
    if (players.length !== 1) return 'unavailable';
    const controls = [...players[0].querySelectorAll('#showGameInfo')].filter(visible);
    if (!controls.length) return 'unavailable';
    const button = controls.find(control => {
      if (control.closest(':disabled, [aria-disabled="true"]')) return false;
      const rect = control.getBoundingClientRect();
      const x = (Math.max(0, rect.left) + Math.min(innerWidth, rect.right)) / 2;
      const y = (Math.max(0, rect.top) + Math.min(innerHeight, rect.bottom)) / 2;
      return control.contains(document.elementFromPoint(x, y));
    });
    if (!button) return 'blocked';
    button.click();
    for (let sample = 0; sample <= 10; sample++) {
      if (surface() !== expectedSurface) return 'stale';
      if (hasVisible(details)) return 'opened';
      if (sample < 10) await new Promise(resolve => setTimeout(resolve, 100));
    }
    return 'unconfirmed';
  }

  globalThis.iceMiceTVOpenGameSheet = async expectedSurface => {
    if (!Number.isSafeInteger(expectedSurface) || expectedSurface < 1) return 'stale';
    if (opening && opening.surface === expectedSurface) return opening.promise;
    const request = {surface: expectedSurface, promise: open(expectedSurface)};
    opening = request;
    try {
      return await request.promise;
    } finally {
      if (opening === request) opening = undefined;
    }
  };
})();
