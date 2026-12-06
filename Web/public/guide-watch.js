'use strict';
// The released venue guide draws each page of results from its tagged catalog.
function connectRinks() {
  for (const actions of document.querySelectorAll('#list .pane-actions:not([data-watch-linked])')) {
    const live = actions.parentElement.querySelector('a[href^="https://watch.livebarn.com/en/video/"]');
    const id = live?.pathname.match(/^\/en\/video\/(\d+)\/live\/?$/)?.[1];
    if (!id) continue;
    const links = ['A','B'].map(pane => {
      const link = document.createElement('a');
      link.href = '/watch?pane=' + pane + '&surface=' + id;
      link.className = 'rink-send';
      link.textContent = 'Watch on rink ' + pane;
      return link;
    });
    actions.dataset.watchLinked = 'true';
    actions.replaceChildren(...links);
  }
}
const venueList = document.getElementById('list');
if (venueList) {
  new MutationObserver(connectRinks).observe(venueList, {childList: true, subtree: true});
  connectRinks();
}
