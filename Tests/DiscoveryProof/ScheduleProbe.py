#!/usr/bin/env python3
"""Read only public team schedules. Example: python3 schedule_probe.py 17096:604602 16881:602127 16881:602129"""
import argparse, collections, datetime, json, pathlib, re, sys, urllib.error, urllib.parse, urllib.request
UTC = datetime.timezone.utc
HOST = 'gamesheetstats.com'
class SameOrigin(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = urllib.parse.urlsplit(newurl)
        if new.scheme != 'https' or new.hostname != HOST:
            raise RuntimeError('Cross-origin redirect')
        return super().redirect_request(req, fp, code, msg, headers, newurl)
http = urllib.request.build_opener(SameOrigin())
def fetch(season, team):
    size, offset = 100, 0
    games, seen = [], set()
    for _ in range(5):
        url = f'https://{HOST}/api/unified-games/{season}?' + urllib.parse.urlencode({'team': team, 'limit':size, 'offset':offset, 'order':'desc'})
        req = urllib.request.Request(url,headers={'Accept':'application/json'})
        with http.open(req,timeout=12) as res:
            if res.status != 200: raise RuntimeError('HTTP '+str(res.status))
            root=json.load(res)
        rows=root.get('data')
        if not isinstance(rows,list) or root.get('status')=='error': raise RuntimeError('Unexpected public schedule format')
        for row in rows:
            gid = str(row.get('gameId') or row.get('id') or '')
            if not gid or gid in seen: raise RuntimeError('Missing or repeated game ID')
            seen.add(gid); games.append(row)
        offset+=len(rows)
        total=(root.get('meta') or {}).get('filtered')
        if total is not None and int(total) < offset: raise RuntimeError('Inconsistent total')
        if int(total)==offset if total is not None else len(rows)<size: return games
        if not rows: raise RuntimeError('Incomplete page')
    raise RuntimeError('Schedule exceeds proof page bound')
def norm(k): return re.sub(r'[^a-z0-9]','',k.lower())
def place_key(k):
    s=norm(k)
    return any(w in s for w in ('location','arena','rink','facility','venue','surface','padname','icesheet','fieldname','livebarn','building','court'))
def clock_key(k):
    return norm(k) in ('date','time','gametime','gamedate','startdate','starttime','endtime','timezone','timezonename','tz','timezoneid','timestamp','timestampzulu','scheduledstart','status','period')
def team(v):
    if not isinstance(v,dict): return None
    d=v.get('division')
    return {k:val for k,val in (('id',v.get('id')),('name',v.get('title')),('division',d.get('title') if isinstance(d,dict) else None)) if val is not None}
def safe_place(v):
    if not isinstance(v,(dict,list)): return v
    if isinstance(v,list): return [safe_place(x) for x in v[:5]]
    keep={}
    for key,value in v.items():
        if norm(key) in ('id','name','title','label','shortname','displayname','abbreviation','shorttitle','city','town','region','state','province','stateprovince','country','timezone','timezoneid','code') or place_key(key):
            keep[key]=safe_place(value)
    # All keys are schema only; safe to report additional venue-related fields to investigate.
    keep['_keys']=sorted(v)
    return keep
def iso_value(v):
    if not isinstance(v,str): return None
    try:
        dt=datetime.datetime.fromisoformat(v.replace('Z','+00:00'))
        return dt.astimezone(UTC).isoformat() if dt.tzinfo else None
    except ValueError: return None
def summarize(g):
    o={'gameId':g.get('gameId') or g.get('id'),'status':g.get('status'),'visitor':team(g.get('visitor')),'home':team(g.get('home'))}
    o['clock']={k:v for k,v in g.items() if clock_key(k) and isinstance(v,(str,bool,int,float))}
    o['utc']=iso_value(g.get('timeStampZulu'))
    o['place']={k:safe_place(v) for k,v in g.items() if place_key(k)}
    return o
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('targets',nargs='+',metavar='SEASON:TEAM');p.add_argument('--catalog',type=pathlib.Path);p.add_argument('--as-of',type=lambda t: datetime.datetime.fromisoformat(t.replace('Z','+00:00'))); args=p.parse_args()
    names={}
    if args.catalog: names={e['id']:e['title'] for e in json.loads(args.catalog.read_text())['events']}
    now=args.as_of or datetime.datetime.now(UTC)
    if not now.tzinfo: p.error('--as-of must include timezone')
    errors=0
    for raw in args.targets:
        if not re.fullmatch(r'[1-9][0-9]*:[1-9][0-9]*',raw):p.error('Expected season and team positive IDs')
        s,t=map(int,raw.split(':'))
        try:
            games=fetch(s,t)
            filtered=[g for g in games if str(t) in [str((g.get(side) or {}).get('id')) for side in ('home','visitor')]]
            print(json.dumps({'season':s,'competition':names.get(s),'team':t,'count':len(games),'confirmed_team_id_rows':len(filtered),'statuses':dict(collections.Counter(str(g.get('status')) for g in filtered)),'game_keys':sorted({k for g in filtered for k in g})}))
            rows=[summarize(g) for g in filtered]
            def proximity(row):
                return abs((datetime.datetime.fromisoformat(row['utc']) - now).total_seconds()) if row['utc'] else 1e12
            for row in sorted(rows,key=proximity)[:10]: print(json.dumps(row,ensure_ascii=False))
        except Exception as e:
            errors+=1
            print(f'Public season {s}/team {t} failed: {e}',file=sys.stderr)
    return 1 if errors else 0
if __name__=='__main__': sys.exit(main())
