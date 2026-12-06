/* Browser counterpart to ScheduledRinkResolver.swift. Only evidence from the
 * catalog can preselect a surface. Text search alone is never confirmation. */
(function (root) {
  'use strict';
  const text = value => typeof value === 'string' ? value.trim().slice(0, 512) : '';
  const words = value => (text(value).normalize('NFKD').replace(/\p{Mark}/gu, '').toLowerCase()
    .replace(/\bsun prarie\b/g, 'sun prairie').match(/[\p{L}\p{N}]+/gu) || []);
  const key = value => words(value).join(' ');
  const starts = (a,b) => b.length > 0 && b.every((value,i) => a[i] === value);
  const contains = (a,b) => b.length > 0 && a.some((_,i) => starts(a.slice(i),b));
  const street = value => words(value).map(v => ({road:'rd',street:'st',avenue:'ave',drive:'dr',boulevard:'blvd'})[v] || v);
  const regionPairs = 'alabama:al,alaska:ak,arizona:az,arkansas:ar,california:ca,colorado:co,connecticut:ct,delaware:de,district of columbia:dc,florida:fl,georgia:ga,hawaii:hi,idaho:id,illinois:il,indiana:in,iowa:ia,kansas:ks,kentucky:ky,louisiana:la,maine:me,maryland:md,massachusetts:ma,michigan:mi,minnesota:mn,mississippi:ms,missouri:mo,montana:mt,nebraska:ne,nevada:nv,new hampshire:nh,new jersey:nj,new mexico:nm,new york:ny,north carolina:nc,north dakota:nd,ohio:oh,oklahoma:ok,oregon:or,pennsylvania:pa,rhode island:ri,south carolina:sc,south dakota:sd,tennessee:tn,texas:tx,utah:ut,vermont:vt,virginia:va,washington:wa,west virginia:wv,wisconsin:wi,wyoming:wy,alberta:ab,british columbia:bc,manitoba:mb,new brunswick:nb,newfoundland and labrador:nl,northwest territories:nt,nova scotia:ns,nunavut:nu,ontario:on,prince edward island:pe,quebec:qc,saskatchewan:sk,yukon:yt'.split(',').map(x => x.split(':'));
  const regions = new Map(regionPairs.flatMap(([name,code]) => [[name,name],[code,name]]));
  const generic = new Set(['ice','arena','rink','center','centre','sports','complex']);
  const matchSheet = (name, qualifier) => {
    const normal = value => words(value).map(w => /^(rinks|sheet|sheets|pad|pads)$/.test(w) ? 'rink' : w);
    const distinctive = values => values.filter(w => !['ice','rink','arena'].includes(w)).join(' ');
    const target = normal(qualifier.join(' '));
    return [name,...text(name).split(' - ')].some(alias => {
      const candidate = normal(alias);
      return candidate.join(' ') === target.join(' ') || !!distinctive(target) && distinctive(candidate) === distinctive(target);
    });
  };
  function qualifier(suffix, state) {
    for (let n=Math.min(suffix.length,3); n>0; n--) {
      if (n === 1 && suffix.length === 1 && suffix[0] === 'on') continue;
      const head=regions.get(suffix.slice(0,n).join(' ')), tail=regions.get(suffix.slice(-n).join(' '));
      if (head) return head === state ? suffix.slice(n) : null;
      if (tail) return tail === state ? suffix.slice(0,-n) : null;
    }
    return suffix;
  }
  function resolver(venues) {
    const sites = venues.map(venue => {
      const name=words(venue.name), city=words(venue.city), state=key(venue.state), address=street(venue.address);
      const names=[name];
      if (name.join(' ')==='new richmond youth hockey association' && city.join(' ')==='new richmond' &&
          state==='wisconsin' && address.join(' ')==='450 sports center rd') {
        names.push(words('new richmond sports center'), words('new richmond sports complex'));
      }
      const hockey=venue.surfaces.filter(s => words(s.sports).includes('hockey'));
      const feeds=hockey.length ? hockey : venue.surfaces;
      return {venue,name,names,city,state,address,feeds};
    });
    return function resolve({location, sheet, address}) {
      const place=words(location), addr=street(address), hasStreet=/^\d/.test(addr[0] || '');
      const knownRegion=addr.filter(w => !/\d/.test(w) && !['us','usa','canada'].includes(w));
      let region;
      for (let n=Math.min(3,knownRegion.length); n>0 && !region; n--) region=regions.get(knownRegion.slice(-n).join(' '));
      const separate=words(sheet);
      const explicit=['tbd','tba','to be determined'].includes(separate.join(' ')) ? [] : separate;
      const raw=[text(location) || text(address),explicit.length && text(sheet)].filter(Boolean).join(' ');
      const named=[], nearby=[];
      for (const site of sites) {
        if (!site.feeds.length || region && region!==site.state) continue;
        const sameStreet=hasStreet && starts(addr,site.address);
        if (hasStreet && !sameStreet) continue;
        const addressPlace=sameStreet ? addr.slice(site.address.length) : addr;
        const cityConfirmed=contains(addressPlace,site.city);
        if (addressPlace.length && !cityConfirmed && !regions.has(addressPlace.join(' '))) continue;
        const name=site.names.find(n => starts(place,n));
        if (name || starts(place,site.city) && (cityConfirmed || site.city.length>1 || place.length>site.city.length)) {
          const extra=qualifier(place.slice((name || site.city).length),site.state);
          if (extra !== null) (name ? named : nearby).push({site,extra:explicit.length ? explicit : extra});
        } else if (sameStreet && cityConfirmed) {
          const marker=place.findLastIndex(w => ['rink','sheet','pad','court'].includes(w));
          named.push({site,extra:explicit.length ? explicit : marker>=0 && marker+1<place.length ? place.slice(marker) : place});
        }
      }
      const options=named.length ? named : nearby;
      const live=feeds => feeds.filter(s => words(s.modes).includes('live')).map(s => String(s.id));
      const result=(ids=[],query=raw,preselected=null,venue=null) => ({ids:[...new Set(ids)],query,preselected,venue});
      if (!options.length) return result();
      if (options.length>1) {
        const hits=options.flatMap(({site,extra}) => live(extra.length ? site.feeds.filter(f => matchSheet(f.name,extra)) : site.feeds));
        return result(hits.length ? hits : options.flatMap(({site}) => live(site.feeds)),text(location)||text(address));
      }
      const {site,extra}=options[0];
      const civic=starts(site.name,site.city) && site.name.slice(site.city.length).every(w => generic.has(w));
      const feeds=extra.length ? site.feeds.filter(f => matchSheet(f.name,extra)) : site.feeds;
      if (!feeds.length) return result(live(site.feeds),raw);
      const ids=live(feeds), reliable=named.length>0 || hasStreet || extra.length>0 || civic;
      if (!ids.length) return result();
      const venue=reliable && !extra.length && feeds.length>1 && Number.isSafeInteger(site.venue.id) ? String(site.venue.id) : null;
      const query=site.venue.name+(extra.length && feeds.length===1 ? ' · '+feeds[0].name : '');
      return result(ids,query,reliable && feeds.length===1 && ids.length===1 ? ids[0] : null,venue);
    };
  }
  const identity = favorite => {
    const r=favorite?.registrations?.[0];
    return /^(?:\d+\/\d+|local-[\da-f-]{36})$/.test(favorite?.rinkIdentity || '') ? favorite.rinkIdentity :
      Number.isSafeInteger(r?.season) && r.season>0 && Number.isSafeInteger(r.team) && r.team>0 ? `${r.season}/${r.team}` : '';
  };
  function nextFixture(games) {
    const sorted=games.filter(g => g && ['live','scheduled'].includes(g.state) && Number.isFinite(Date.parse(g.time)))
      .sort((a,b) => Number(b.state==='live')-Number(a.state==='live') || Date.parse(a.time)-Date.parse(b.time));
    const game=sorted[0] || null;
    const opponents=g => [key(g.away),key(g.home)].sort().join('/');
    const conflictsField=(a,b) => !!a && !!b && key(a)!==key(b);
    return {game, conflict:!!game && sorted.some(other => other.state===game.state && Date.parse(other.time)===Date.parse(game.time) &&
      (opponents(other)!==opponents(game) || conflictsField(other.location,game.location) || conflictsField(other.sheet,game.sheet)))};
  }
  root.IceMiceRinkResolver = {resolver, identity, words, nextFixture};
})(globalThis);