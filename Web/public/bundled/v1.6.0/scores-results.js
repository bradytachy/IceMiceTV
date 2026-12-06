(() => {
  'use strict';

  const publicHost = host => /^(?:(?:www|next)\.)?gamesheet(?:stats\.com|inc\.com|\.app)$/i.test(host);
  if (location.protocol !== 'https:' || !publicHost(location.hostname)) return;

  const clean = value => String(value ?? '').trim().replace(/\s+/g, ' ');
  const key = value => clean(value).normalize('NFKD').replace(/\p{Mark}/gu, '')
    .toLowerCase().replace(/[^\p{Letter}\p{Number}]+/gu, '');
  const text = element => clean(element?.innerText || element?.textContent);
  const pair = /^(\d{1,3})\s*[-–—]\s*(\d{1,3})(?:\s*\(?(?:OT|SO)\)?)?$/i;
  const number = /^\d{1,3}$/;
  const finalStatus = /^(?:final|completed)(?:\s*[/(-]?\s*(?:\d*OT|SO)\)?)?$/i;
  const otherStatus = /^(?:live|in progress|in-progress|scheduled|upcoming|cancelled|canceled|postponed|suspended|intermission|(?:1st|2nd|3rd)(?: period)?)$/i;
  const sectionKind = label => {
    if (/^(?:completed games|final scores|final results)$/i.test(label)) return 'completed';
    if (/^(?:(?:all|upcoming|scheduled|live) games|games in progress)$/i.test(label)) return 'other';
    return '';
  };

  function parts(node) {
    if (node.nodeType === 3) return node.textContent.split(/\n/).map(clean).filter(Boolean);
    if (['SVG', 'IMG', 'STYLE', 'SCRIPT'].includes(node.tagName?.toUpperCase())) return [];
    return Array.from(node.childNodes).flatMap(parts);
  }

  function team(cell) {
    const lines = parts(cell).filter(value => !/^(?:visitor|away|home):?$/i.test(value) && !number.test(value));
    const name = lines[0] || '';
    const parenthetical = name.match(/^(.+?)\s+\(([^)]+)\)$/);
    return {
      name: parenthetical ? clean(parenthetical[1]) : name,
      division: clean(parenthetical?.[2] || lines.slice(1).join(' ')).replace(/^\((.*)\)$/, '$1')
    };
  }

  function gameURL(row) {
    const links = row.tagName === 'A' ? [row] : row.querySelectorAll('a[href]');
    for (const link of links) {
      try {
        const url = new URL(link.getAttribute('href'), location.href);
        if (url.protocol === 'https:' && publicHost(url.hostname) && !url.username && !url.password &&
            /^\/seasons\/\d+\/games\/\d+\/?$/.test(url.pathname)) return url.origin + url.pathname;
      } catch { /* A row can contain unrelated controls and links. */ }
    }
    return '';
  }

  function columns(labels) {
    const column = pattern => labels.findIndex(label => pattern.test(label));
    return {
      date: column(/^(?:game )?date(?:\s*[/&]\s*time)?[\s↑↓▲▼]*$/i),
      away: column(/^(?:visitor|away)(?: team)?$/i),
      home: column(/^home(?: team)?$/i),
      status: column(/^(?:game )?status$/i),
      division: column(/^division$/i)
    };
  }

  function readRow(row, cells, values, layout, completed) {
    // Public games tables sometimes leave the score column unlabeled or split it in two.
    const awayIndex = layout.away;
    let homeIndex = layout.home;
    let scores;
    const middle = values.findIndex((value, i) => i > awayIndex && i <= homeIndex + 1 && pair.test(value));
    if (middle >= 0) {
      scores = values[middle].match(pair).slice(1, 3).map(Number);
      if (homeIndex <= middle) homeIndex = middle + 1;
    } else if (number.test(values[awayIndex + 1]) && number.test(values[awayIndex + 2])) {
      scores = values.slice(awayIndex + 1, awayIndex + 3).map(Number);
      homeIndex = Math.max(homeIndex, awayIndex + 3);
    } else {
      // Some responsive layouts place each final score within its team's cell.
      const sideScore = index => cells[index] ? parts(cells[index]).filter(part => number.test(part)) : [];
      const awayScores = sideScore(awayIndex), homeScores = sideScore(homeIndex);
      if (awayScores.length !== 1 || homeScores.length !== 1) return null;
      scores = [Number(awayScores[0]), Number(homeScores[0])];
    }
    if (!cells[awayIndex] || !cells[homeIndex]) return null;
    // Rows may contain a division header or a game number with the word "Final".
    // Only a status field/label, or the provider's Completed Games section, confirms the result.
    const afterScore = index => index > layout.home ? index + homeIndex - layout.home : index;
    const status = values[afterScore(layout.status)] || '';
    if (otherStatus.test(status) || values.some(value => otherStatus.test(value))) return null;
    if (!(completed || finalStatus.test(status))) return null;
    if (status && !finalStatus.test(status)) return null;
    const date = values[layout.date] || '';
    if (!date || /^\d+$/.test(date) || !Number.isFinite(Date.parse(date))) return null;
    const away = team(cells[awayIndex]), home = team(cells[homeIndex]);
    if (!away.name || !home.name) return null;
    const division = values[afterScore(layout.division)] || '';
    return {away: away.name, home: home.name, awayScore: scores[0], homeScore: scores[1],
      awayDivision: away.division || division, homeDivision: home.division || division, date, url: gameURL(row)};
  }

  function hidden(element) {
    // GameSheet may render desktop and mobile versions of the same results.
    for (let node = element; node; node = node.parentElement) {
      if (node.hidden || node.getAttribute('aria-hidden') === 'true') return true;
      if (typeof getComputedStyle === 'function' && getComputedStyle(node).display === 'none') return true;
    }
    return false;
  }

  function extract(teamNames, division = '') {
    const names = new Set((Array.isArray(teamNames) ? teamNames : [teamNames]).filter(Boolean).map(key).filter(Boolean));
    const divisionKey = key(division);
    const completedFilter = new URL(location.href).searchParams.get('filter[status]') === 'completed';
    function matches(name, level) {
      const teamKey = key(name), levelKey = key(level);
      if (divisionKey && !levelKey) {
        // Some providers' team entries include the division in the name itself.
        return Array.from(names).some(alias => teamKey === alias + divisionKey ||
          (teamKey === alias && teamKey.endsWith(divisionKey)));
      }
      return (names.has(teamKey) || names.has(teamKey + levelKey)) && (!divisionKey || levelKey === divisionKey);
    }
    const games = [], seenURLs = new Set();
    let ready = false, section = '', header = null;
    // Both semantic tables and the provider's responsive grids expose these column headings.
    for (const row of document.body?.querySelectorAll('*') || []) {
      if (row.childElementCount < 3) {
        const label = row.childElementCount ? clean(Array.from(row.childNodes)
          .filter(node => node.nodeType === 3).map(node => node.textContent).join(' ')) : text(row);
        const nextSection = sectionKind(label);
        if (nextSection && !['OPTION', 'BUTTON', 'A'].includes(row.tagName) && !hidden(row)) {
          section = nextSection;
          header = null;
        }
        // The provider's empty state can replace the entire table, including its heading.
        if (/^no (?:completed )?games found\.?$/i.test(label) && !hidden(row)) ready = true;
        continue;
      }
      if (row.childElementCount > 20) continue;
      const cells = Array.from(row.children);
      const labels = cells.map(text);
      const layout = columns(labels);
      if (layout.date >= 0 && layout.away >= 0 && layout.home >= 0 && !hidden(row)) {
        header = layout;
        continue;
      }
      // Stacked cards sometimes label each field directly instead of sharing a header row.
      const own = columns(cells.map(cell => clean(cell.getAttribute('data-label') || cell.getAttribute('aria-label'))));
      const active = own.date >= 0 && own.away >= 0 && own.home >= 0 ? own : header;
      if (!active) continue;
      const game = readRow(row, cells, labels, active, section ? section === 'completed' : completedFilter);
      if (!game || hidden(row)) continue;
      ready = true;
      if (!(matches(game.home, game.homeDivision) || matches(game.away, game.awayDivision))) continue;
      if (game.url && seenURLs.has(game.url)) continue;
      if (game.url) seenURLs.add(game.url);
      games.push(game);
    }
    games.sort((a, b) => Date.parse(b.date) - Date.parse(a.date));
    return {ready, confirmedEmpty: ready && !games.length, matched: games.length, games: games.slice(0, 5)};
  }

  window.iceMiceTVScores = {extract};
})();
