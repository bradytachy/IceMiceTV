// The official player keeps its media, controls, notices and overlays in place.
(() => {
  'use strict';
  if (location.origin !== 'https://watch.livebarn.com') return;
  const liveRoute = /^\/(?:[a-z]{2}\/)?video\/(\d+)\/live\/?$/;
  let reportedFit = false;
  const send = (state, seconds = 0, frames = 0, aspect = 0) => {
    reportedFit = Boolean(fitted);
    window.webkit.messageHandlers.iceMiceTVMedia.postMessage({state, seconds, frames, fitted: reportedFit,
      ...(aspect > 0 && Number.isFinite(aspect) ? {aspect} : {}),
      surface: Number(location.pathname.match(/\/video\/(\d+)\/live\/?$/)?.[1]) || 0});
  };
  let lastVideo, lastTime = 0, lastFrames = 0, lastState, lastPath;
  let started = false, signInClicked = false, lastAdvance = 0, presented = 0, lastReport = 0, lastReportedAspect = 0;
  const frameCount = video => Math.max(presented, video.getVideoPlaybackQuality?.().totalVideoFrames || 0, video.webkitDecodedFrameCount || 0);
  function trackFrames(video) {
    if (!video.requestVideoFrameCallback) return;
    video.requestVideoFrameCallback((_, info) => {
      if (video !== lastVideo) return;
      presented = info.presentedFrames;
      trackFrames(video);
    });
  }
  const visible = e => e && e.getClientRects().length > 0;

  let theater = false, fitted = null, fittedVideo = null, shape = '', backdrop = null, previousStyles = [];
  let stageAspect = 0;
  let lastPresentationActivity = 0;
  let chromeObserver = null;
  const hiddenChrome = new Map();
  function style(element, name, value) {
    const css = element.style;
    const oldValue = css.getPropertyValue(name), priority = css.getPropertyPriority(name);
    css.setProperty(name, value, 'important');
    previousStyles.push({ css, name, oldValue, priority, applied: css.getPropertyValue(name) });
  }
  function restorePlayer() {
    chromeObserver?.disconnect();
    chromeObserver = null;
    for (const [element, saved] of hiddenChrome) restoreChrome(element, saved);
    hiddenChrome.clear();
    backdrop?.remove();
    backdrop = null;
    for (const { css, name, oldValue, priority, applied } of previousStyles.reverse()) {
      if (css.getPropertyValue(name) !== applied || css.getPropertyPriority(name) !== 'important') continue;
      if (oldValue) css.setProperty(name, oldValue, priority);
      else css.removeProperty(name);
    }
    previousStyles = [];
    fitted = null;
    fittedVideo = null;
    stageAspect = 0;
    shape = '';
  }

  function hideSiteChrome(root) {
    const hidden = new Set();
    // The watch site's sticky MUI AppBar has z-index 4000, above its dialogs and our stage.
    // Hide just the outside navigation so GameSheet and other player overlays keep their layer order.
    for (const bar of document.querySelectorAll('header, [role="banner"].MuiAppBar-root')) {
      if (root.contains(bar) || bar.contains(root)) continue;
      const siteHeader = bar.matches('.MuiAppBar-root, .appBar') ||
        (getComputedStyle(bar).position === 'sticky' && bar.querySelector('img[alt="LiveBarn Logo" i]'));
      if (siteHeader) hidden.add(bar);
    }
    if (root.matches('section[class*="videoLayers__"]')) {
      // Match the published wordmark's 398×116 PNG header, encoded length, and compressed
      // data trailer (including its IDAT checksum). Other artwork can occupy the same slot.
      for (const img of root.querySelectorAll(':scope > img[class*="styles-module_logo__"]')) {
        const src = img.getAttribute('src');
        if (src?.length === 5342 && src.startsWith('data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAY4AAAB0CAMAAAClpCWF') &&
            src.endsWith('9b+qfBT8d34ArdvwqbHaXdAAAAAASUVORK5CYII=') &&
            !img.closest('button, a, [role="button"]')) hidden.add(img);
      }
    }
    for (const [element, saved] of hiddenChrome) {
      if (!hidden.has(element)) {
        restoreChrome(element, saved);
        hiddenChrome.delete(element);
      }
    }
    for (const element of hidden) {
      const css = element.style;
      const value = css.getPropertyValue('display'), priority = css.getPropertyPriority('display');
      if (value === 'none' && priority === 'important') continue;
      hiddenChrome.set(element, {value, priority});
      css.setProperty('display', 'none', 'important');
    }
  }

  function restoreChrome(element, saved) {
    const css = element.style;
    if (css.getPropertyValue('display') !== 'none' || css.getPropertyPriority('display') !== 'important') return;
    if (saved.value) css.setProperty('display', saved.value, saved.priority);
    else css.removeProperty('display');
  }

  function showsPrompt(el, root) {
    if (root.contains(el) || !visible(el) || el.closest('[hidden], [inert], [aria-hidden="true"]')) return false;
    const css = getComputedStyle(el);
    const box = el.getBoundingClientRect();
    if (css.visibility !== 'visible' || css.opacity === '0' || box.width <= 1 || box.height <= 1) return false;
    // ARIA live regions can stay mounted and empty between announcements.
    return el.getAttribute('role') !== 'alert' || !!(el.textContent.trim() || el.querySelector('input,button,a[href]'));
  }
  function fitPlayer(video, state) {
    let root = null;
    const advancing = state === 'playing' || (state === 'clock' && video?.videoWidth > 0);
    if (advancing) lastPresentationActivity = Date.now();
    const holdStage = fittedVideo === video && (state === 'paused' ||
      (state === 'buffering' && Date.now() - lastPresentationActivity < 7500));
    if (theater && liveRoute.test(location.pathname) && video && (advancing || holdStage)) {
      // LiveBarn's player section encloses its camera controls and on-ice overlays.
      const section = video.closest('section[class*="videoLayers__"]') || video.closest('section');
      root = (section?.matches('[class*="videoLayers__"]') || section?.querySelector('#jwplayer-container')) ?
        section : video.closest('.jwplayer, .video-js, [data-shaka-player-container]');
      if (root) {
        const prompts = document.querySelectorAll('dialog[open],[role="dialog"],[role="alertdialog"],[aria-modal="true"],[role="alert"],input[type="password"]');
        if ([...prompts].some(el => showsPrompt(el, root))) root = null;
      }
    }
    const sizeKey = root ? [video.videoWidth, video.videoHeight, video.style.aspectRatio,
      root.querySelector('[class*="splitVideoContainer__"]')?.className].join('|') : '';
    if (fitted === root && (!root || fittedVideo === video) && shape === sizeKey) {
      if (root) hideSiteChrome(root); // The responsive watch shell can remount its AppBar during playback.
      return;
    }
    restorePlayer();
    if (!root) return;
    // Fit and center the original stage, including the scoreboard, at its own aspect ratio.
    const box = root.getBoundingClientRect();
    const decodedAspect = video.videoWidth / video.videoHeight;
    const ownStage = !root.querySelector('[class*="splitVideoContainer__"]');
    const ratio = ownStage && decodedAspect > 0 && Number.isFinite(decodedAspect) ? decodedAspect : box.width / box.height;
    if (!Number.isFinite(ratio) || ratio <= 0) return;
    // Keep fixed positioning relative to this WebView, even inside a transformed site layout.
    const normal = { transform: 'none', perspective: 'none', filter: 'none', 'backdrop-filter': 'none',
      contain: 'none', 'will-change': 'auto', 'content-visibility': 'visible', 'clip-path': 'none', 'z-index': 'auto' };
    for (let el = root.parentElement; el; el = el.parentElement) {
      const current = getComputedStyle(el);
      for (const [name, value] of Object.entries(normal)) {
        const existing = current.getPropertyValue(name);
        if (existing && existing !== value) style(el, name, value);
      }
    }
    style(document.documentElement, 'overflow', 'hidden');
    backdrop = document.createElement('div');
    backdrop.setAttribute('aria-hidden', 'true');
    for (const [name, value] of Object.entries({
      position: 'fixed', inset: '0', 'z-index': '1199', background: 'black'
    })) backdrop.style.setProperty(name, value, 'important');
    root.before(backdrop);
    for (const [name, value] of Object.entries({
      position: 'fixed', top: '0', right: '0', bottom: '0', left: '0', 'z-index': '1200',
      'margin-top': 'auto', 'margin-right': 'auto', 'margin-bottom': 'auto', 'margin-left': 'auto',
      width: `min(100vw, ${100 * ratio}vh)`, height: `min(100vh, ${100 / ratio}vw)`,
      'max-width': 'none', 'max-height': 'none',
      'box-sizing': 'border-box', 'background-color': 'black', 'border-radius': '0', '--container-radius': '0px'
    })) style(root, name, value);
    style(video, 'object-fit', 'contain');
    fitted = root;
    fittedVideo = video;
    stageAspect = ratio;
    shape = sizeKey;
    hideSiteChrome(root);
    if (typeof MutationObserver === 'function') {
      chromeObserver = new MutationObserver(changes => {
        if (fitted?.isConnected && changes.some(change => change.type === 'attributes' ?
          change.target.matches('img,header,[role="banner"]') :
          [...change.addedNodes, ...change.removedNodes].some(node => node.nodeType === 1))) {
          hideSiteChrome(fitted);
        }
      });
      chromeObserver.observe(document.documentElement, {childList: true, subtree: true, attributes: true,
        attributeFilter: ['src', 'class']});
    }
  }
  globalThis.iceMiceTVSetTheater = enabled => {
    theater = enabled === true;
    fitPlayer(lastVideo, lastState);
  };

  let mute = null, restoredPrimary = null;
  const silenced = new WeakSet();
  function syncAudio(primary) {
    if (mute === null || !liveRoute.test(location.pathname)) return;
    for (const media of document.querySelectorAll('audio, video')) {
      if (mute && !media.muted) {
        silenced.add(media);
        media.muted = true;
      } else if (!mute && silenced.delete(media)) media.muted = false;
    }
    if (!mute && primary && primary !== restoredPrimary) {
      primary.muted = false;
      restoredPrimary = primary;
    }
  }
  globalThis.iceMiceTVSetMuted = enabled => {
    mute = enabled === true;
    restoredPrimary = null;
    syncAudio(lastVideo);
  };

  globalThis.iceMiceTVTogglePlayback = async () => {
    if (!liveRoute.test(location.pathname) || !lastVideo?.isConnected || lastVideo.error || lastVideo.ended) return false;
    started = true; // Respect an explicit pause even at the first frame.
    if (!lastVideo.paused) { lastVideo.pause(); return true; }
    try { await lastVideo.play(); return true; }
    catch { return false; }
  };

  function sample() {
    if (lastPath !== location.pathname) {
      lastPath = location.pathname;
      lastState = undefined;
      signInClicked = false;
      restorePlayer();
      send('navigation');
    }
    if (!liveRoute.test(location.pathname)) return;
    const videos = [...document.querySelectorAll('video')];
    const video = videos.find(v => visible(v) && v.matches?.('[class*="styles-module_player__"]')) ||
      videos.find(v => visible(v) && !v.paused) || videos.find(visible) || videos[0];
    syncAudio(video);
    if (!video) {
      const lostVideo = Boolean(lastVideo);
      lastVideo = undefined;
      lastState = undefined;
      if (fitted) restorePlayer();
      if (lostVideo) send('noVideo');
      if (!signInClicked) {
        const action = [...document.querySelectorAll('main a,main button,[role=main] a,[role=main] button')]
          .find(e => visible(e) && /^(?:log in|sign in)(?: to (?:watch|continue))?$/i.test(e.textContent.trim()) &&
             (!e.href || new URL(e.href, location.href).origin === location.origin));
        if (action) {
          signInClicked = true;
          const route = location.pathname;
          Promise.resolve(window.webkit.messageHandlers.iceMiceTVSignIn.postMessage('open')).then(answer => {
            if (answer !== 'allow' || location.pathname !== route) return;
            if (action.isConnected && visible(action)) action.click();
            else signInClicked = false;
          }).catch(() => {});
        }
      }
      return;
    }
    if (video !== lastVideo) {
      lastVideo = video;
      presented = 0;
      trackFrames(video);
      lastTime = video.currentTime;
      lastFrames = frameCount(video);
      lastAdvance = 0;
      started = false;
      lastState = undefined;
    }
    if (!started && video.paused && !video.ended && video.readyState >= 2 && !video.currentTime) {
      started = true;
      video.play()?.catch(() => {});
    }
    const frames = frameCount(video);
    const seconds = video.currentTime;
    const progressed = !video.paused && !video.seeking && !video.ended && video.readyState >= 2 &&
      seconds > lastTime + 0.03 && frames > lastFrames;
    if (progressed) lastAdvance = Date.now();
    let state;
    if (video.error) state = 'error';
    else if (video.ended) state = 'ended';
    else if (video.paused) state = 'paused';
    else if (lastAdvance && Date.now() - lastAdvance < 3500) state = 'playing';
    else if (seconds > lastTime + 0.03 && !frames) state = 'clock';
    else state = 'buffering';
    fitPlayer(video, state);
    const mediaAspect = stageAspect || video.videoWidth / video.videoHeight;
    const aspect = Number.isFinite(mediaAspect) && mediaAspect > 0 ? mediaAspect : 0;
    if (lastState !== state || Boolean(fitted) !== reportedFit || Math.abs(aspect - lastReportedAspect) > 0.001 ||
        (progressed && Date.now() - lastReport >= 2000)) {
      send(state, seconds, frames, aspect);
      lastReportedAspect = aspect;
      lastReport = Date.now();
    }
    lastState = state;
    lastTime = seconds;
    lastFrames = frames;
  }
  setInterval(sample, 1000);
  sample();
})();
