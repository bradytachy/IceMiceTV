"""Check which public box-score data GameSheet serves. Log field names only."""
from urllib.request import urlopen
from urllib.parse import urljoin, urlsplit
from html.parser import HTMLParser
import re, json
base = 'https://gamesheetstats.com'
page = base + '/seasons/17096/games/3224064'
class Assets(HTMLParser):
    scripts = []
    def handle_starttag(self, tag, pairs):
        attrs = dict(pairs)
        src = attrs.get('src') or attrs.get('href', '')
        if '.js' in src and tag in ('script','link'):
            self.scripts.append(urljoin(page, src))
html = urlopen(page, timeout=15).read().decode()
assets = Assets(); assets.feed(html)
print('JS files', list(dict.fromkeys(assets.scripts))[:20])
print('Embedded data', [key for key in ['__NUXT__','__NEXT_DATA__','"goalies"','"roster"','"shots"'] if key in html])
seen = set()
def inspect(url, depth=0):
    if url in seen or len(seen)>90 or urlsplit(url).hostname != 'gamesheetstats.com': return
    seen.add(url)
    try: js = urlopen(url, timeout=10).read().decode()
    except (OSError, UnicodeError): return
    for match in re.finditer(r'["\x27\x60]([^"\x27\x60\s]{0,120}(?:box-score|boxscore|game-stats|getgamestats|game-details)[^"\x27\x60\s]{0,90})["\x27\x60]', js, re.I):
        print('Box score route', match.group(1)[:200])
    if depth == 0:
        for path in set(re.findall(r'["\x27]([^"\x27\s]{1,170}\.js)["\x27]',js)):
            if re.search('box|game|score',path,re.I): inspect(urljoin(url,path),1)
for script in dict.fromkeys(assets.scripts): inspect(script)
