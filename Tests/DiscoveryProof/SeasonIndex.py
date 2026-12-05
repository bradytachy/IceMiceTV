#!/usr/bin/env python3
"""Bounded experiment: find publicly named events in a date window, then index each event's published teams."""
import argparse
import calendar
import concurrent.futures
import datetime as dt
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urljoin, urlsplit
from urllib.request import Request, urlopen

API = 'https://gateway.gamesheet.io/stats/seasons/search'
SITE = 'https://gamesheetstats.com'
MONTHS = {name.lower(): month for month in range(1, 13)
          for name in (calendar.month_abbr[month], calendar.month_name[month])}
WORD_MONTH = '(' + '|'.join(sorted(MONTHS, key=len, reverse=True)) + ')'
DAY = r'(\d{1,2})(?:st|nd|rd|th)?'
NAMED = re.compile(r'\b' + WORD_MONTH + r'\.?\s+' + DAY +
                   r'(?:\s*(?:-|–|—|to|&|and|/)\s*(?:' + WORD_MONTH + r'\.?\s+)?' +
                   DAY + r')?(?:\s*,?\s*(20\d\d))?\b', re.I)
NUMERIC = re.compile(r'(?<![\d/-])(\d{1,2})/(\d{1,2})(?:/(20\d\d|\d\d))?(?![\d/])')
ISO = re.compile(r'\b20\d{2}-\d{2}-\d{2}\b')

def request(url, accept):
    host = urlsplit(url).hostname
    req = Request(url, headers={'Accept': accept, 'User-Agent': 'IceMiceTV public team directory proof/1.0'})
    with urlopen(req, timeout=12) as response:
        if urlsplit(response.url).hostname != host or urlsplit(response.url).scheme != 'https':
            raise ValueError('unexpected redirected origin')
        data = response.read(12 * 1024 * 1024 + 1)
        if len(data) > 12 * 1024 * 1024:
            raise ValueError('response exceeds per-request size limit')
        return data

def rows(data):
    decoded = json.loads(data)
    if not isinstance(decoded, dict) or not isinstance(decoded.get('data'), list) or decoded.get('status') == 'error':
        raise ValueError('unexpected public response format')
    return decoded.get('meta') or {}, decoded['data']

def years(text):
    return {int(x) for x in re.findall(r'\b20\d{2}\b', str(text))}

def event_range(item, start, end):
    title = item['title']
    year_hints = years(item.get('stats_year') or '') | years(title)
    windows = []
    def append(y, m, d, m2, d2):
        try:
            first = dt.date(y, m, d)
            last = dt.date(y + (m2 < m), m2, d2)
        except ValueError:
            return
        if first <= end and last >= start and 0 <= (last-first).days <= 14:
            windows.append((first, last))
    for hit in NAMED.finditer(title):
        month, day, month2, day2, year = hit.groups()
        m1 = MONTHS[month.lower()]
        m2 = MONTHS[month2.lower()] if month2 else m1
        for y in ([int(year)] if year else year_hints):
            append(y, m1, int(day), m2, int(day2 or day))
    for match in NUMERIC.finditer(title):
        m, d, y = (int(v) if v else None for v in match.groups())
        for year in ([y + (2000 if y < 100 else 0)] if y else year_hints):
            append(year, m, d, m, d)
    for iso in ISO.findall(title):
        try: date = dt.date.fromisoformat(iso)
        except ValueError: continue
        append(date.year, date.month, date.day, date.month, date.day)
    return min(windows, key=lambda r: (abs((r[0]-start).days) + abs((r[1]-end).days),r)) if windows else None

def search_words(start, end):
    words = []
    for i in range((end-start).days + 1):
        day = start + dt.timedelta(days=i)
        words.extend((f'{calendar.month_abbr[day.month]} {day.day}',
                      f'{calendar.month_name[day.month]} {day.day}',
                      f'{day.month}/{day.day}', f'{day.month:02d}/{day.day:02d}'))
    return list(dict.fromkeys(words + [str(start.year), str(end.year)]))

def directory(q):
    _, result = rows(request(API+'?'+urlencode({'filter[query]': q}), 'application/json'))
    return result

def identifier(value):
    # Stats IDs only. Ignore slugs and other kinds of identity.
    if re.fullmatch(r'[1-9][0-9]*', str(value)):
        return int(value)
    return None

class Standings(HTMLParser):
    def __init__(self, season):
        super().__init__(convert_charrefs=True)
        self.season = season
        self.teams = {}
        self.team = None
        self.label = []

    def handle_starttag(self, tag, attrs):
        if tag != 'a': return
        self.team = None
        self.label = []
        href = dict(attrs).get('href') or ''
        url = urlsplit(urljoin(SITE + '/', href))
        if url.scheme == 'https' and url.netloc == 'gamesheetstats.com':
            match = re.fullmatch(r'/seasons/(\d+)/teams/(\d+)(?:/[^/?#]+)?/?', url.path)
            if match and int(match[1]) == self.season:
                self.team = identifier(match[2])

    def handle_data(self, text):
        if self.team: self.label.append(text)

    def handle_endtag(self, tag):
        if tag != 'a': return
        if self.team:
            name = ' '.join(' '.join(self.label).split())
            if name and len(name) <= 160:
                self.teams[self.team] = {'id': self.team, 'name': name, 'division': ''}
        self.team = None
        self.label = []

def roster(season, max_pages):
    base = f'{SITE}/seasons/{season}/standings'
    issues = []
    try:
        page = Standings(season)
        page.feed(request(base,'text/html').decode('utf-8',errors='replace'))
        page.close()
        if page.teams:
            return sorted(page.teams.values(), key=lambda t:t['id']), 'public standings links', issues
        issues.append('standings HTML contained no public team links')
    except (ValueError, OSError, URLError, TimeoutError) as e:
        issues.append(f'standings: {e}')
    teams = {}
    offset = 0
    previous = set()
    try:
        for _ in range(max_pages):
            qs = urlencode({'limit':100, 'offset':offset, 'order':'desc'})
            meta, games = rows(request(f'{SITE}/api/unified-games/{season}?{qs}','application/json'))
            if games:
                signature=tuple(str(game.get('gameId') or game.get('id') or '') for game in games if isinstance(game,dict))
                if any(signature) and signature in previous: raise ValueError('repeated schedule page')
                previous.add(signature)
            for game in games:
                if not isinstance(game,dict): continue
                for key in ('home','visitor'):
                    t = game.get(key)
                    if not isinstance(t,dict): continue
                    uid, name = identifier(t.get('id')), t.get('title')
                    if uid and isinstance(name,str) and name.strip():
                        div = t.get('division')
                        teams[uid] = {'id':uid, 'name':name.strip(), 'division':str(div.get('title') or '') if isinstance(div,dict) else ''}
            offset += len(games)
            total = meta.get('filtered', meta.get('total')) if isinstance(meta,dict) else None
            if str(total).isdigit():
                done = offset >= int(total)
            else:
                done = len(games) < 100
            if done:
                return sorted(teams.values(), key=lambda t:t['id']), 'public schedule', issues
            if not games: raise ValueError('schedule stopped before reported total')
        issues.append(f'schedule capped at {max_pages} pages')
    except (ValueError, OSError, URLError, TimeoutError) as e:
        issues.append(f'schedule: {e}')
    return sorted(teams.values(), key=lambda t:t['id']), 'partial schedule' if teams else 'unavailable', issues

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--start', type=dt.date.fromisoformat, default=dt.date(2026,12,4))
    p.add_argument('--end', type=dt.date.fromisoformat, default=dt.date(2026,12,6))
    p.add_argument('--max-events', type=int, default=24)
    p.add_argument('--max-pages', type=int, default=3)
    p.add_argument('--team', default='', help='Display indexed matches (does not constrain directory or roster requests)')
    p.add_argument('--output', type=Path, help='Write only competition metadata and public team records as JSON')
    args = p.parse_args()
    if not (0 <= (args.end-args.start).days <= 6 and 1<=args.max_events<=100 and 1<=args.max_pages<=6):
        p.error('date window must be 1–7 days; --max-events 1–100; --max-pages 1–6')
    words = search_words(args.start,args.end)
    events, span, tally, errors = {}, {}, {}, []
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        found = {pool.submit(directory, q):q for q in words}
        for f in concurrent.futures.as_completed(found):
            q = found[f]
            try:
                result = f.result()
                tally[q]=len(result)
                for row in result:
                    if not isinstance(row,dict): continue
                    uid=identifier(row.get('id'))
                    if not uid or not isinstance(row.get('title'),str): continue
                    period=event_range(row,args.start,args.end)
                    if not period: continue
                    span[uid] = period
                    league=row.get('league')
                    events[uid]={'id':uid,'title':row['title'], 'period':[s.isoformat() for s in period],
                                 'league':str(league.get('title') or '') if isinstance(league,dict) else ''}
            except (ValueError, OSError, URLError, TimeoutError) as e:
                errors.append(f'directory {q!r}: {e}')
        def rank(uid):
            first,last=span[uid]
            return abs((first-args.start).days)+abs((last-args.end).days),abs((last-first).days),events[uid]['title'].casefold(),uid
        prioritized=sorted(events,key=rank)
        ids = prioritized[:args.max_events]
        futures={pool.submit(roster,uid,args.max_pages):uid for uid in ids}
        for f in concurrent.futures.as_completed(futures):
            uid=futures[f]
            teams, source, issues = f.result()
            events[uid].update(teams=teams,source=source)
            for issue in issues: errors.append(f'season {uid}: {issue}')
    selected = [events[uid] for uid in ids]
    metadata = {'start':str(args.start),'end':str(args.end),'directory_rows':dict(sorted(tally.items())),
                'eligible_event_count':len(events),'processed_event_count':len(selected),
                'team_entries':sum(len(ev['teams']) for ev in selected),'errors':errors}
    print(json.dumps(metadata,indent=2,sort_keys=True))
    if args.team:
        needle=args.team.casefold().strip()
        matches=[(ev,t) for ev in selected for t in ev['teams'] if needle in t['name'].casefold()]
        print(f'{len(matches)} matching team records:')
        for ev,t in matches:
            print(f"{t['name']} | {t['division']} | {ev['title']} | {SITE}/seasons/{ev['id']}/teams/{t['id']}/preview")
    if args.output:
        args.output.write_text(json.dumps({'coverage':metadata,'events':selected},ensure_ascii=False),encoding='utf-8')
    return 0 if metadata['team_entries'] else 1
if __name__=='__main__':
    sys.exit(main())
