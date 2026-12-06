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

const favoriteTeams = document.getElementById('favorite-teams');
if (favoriteTeams) {
  const add = document.getElementById('add-team');
  add.onclick = () => { location.href = '/scores?add=1'; };
  function showFavoriteTeams() {
    let favorites;
    try { favorites = JSON.parse(localStorage.getItem('icemicetv.web.score-teams.v1')); } catch {}
    const items = (Array.isArray(favorites) ? favorites : []).flatMap(favorite => {
      const registration = Array.isArray(favorite?.registrations) && favorite.registrations.find(r =>
        Number.isSafeInteger(r?.season) && r.season > 0 && Number.isSafeInteger(r.team) && r.team > 0);
      if (!registration || typeof favorite.name !== 'string' || !favorite.name.trim()) return [];
      const item = document.createElement('li');
      const link = document.createElement('a');
      link.className = 'team-shortcut';
      link.href = '/scores?season=' + registration.season + '&team=' + registration.team;
      const name = document.createElement('span');
      name.textContent = favorite.name;
      const arrow = document.createElement('span');
      arrow.textContent = '›'; arrow.setAttribute('aria-hidden', 'true');
      link.append(name, arrow); item.append(link);
      return [item];
    });
    document.getElementById('team-list').replaceChildren(...items);
    document.getElementById('empty-teams').hidden = items.length > 0;
    favoriteTeams.hidden = false;
  }
  showFavoriteTeams();
  window.addEventListener('pageshow', showFavoriteTeams);
  window.addEventListener('storage', event => {
    if (!event.key || event.key === 'icemicetv.web.score-teams.v1') showFavoriteTeams();
  });
}
