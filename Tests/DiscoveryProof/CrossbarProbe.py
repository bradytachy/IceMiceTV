"""Inspect SHAW's two public Crossbar games pages. Optionally read a local HTML sample."""
import calendar
import json
import re
import sys
from datetime import date
import ipaddress
from html.parser import HTMLParser
from urllib.parse import parse_qs, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

MONTHS = {m.lower(): i for i, m in enumerate(calendar.month_abbr) if m}
OPPONENT = re.compile(r"^(?:vs\.?\s+|@\s*)(.+)$", re.I)
CLOCK = re.compile(r"^(?:\d{1,2}:\d{2}\s*[AP]M|TBD)$", re.I)
SCORE = re.compile(r"^(\d{1,3})\s*[-–]\s*(\d{1,3})\s*\(([WLT])\)$", re.I)
ATTRIBUTES = {"id", "itemprop", "href", "datetime", "data-game-id", "data-event-id", "data-location-id",
              "data-venue-id", "data-rink-id", "data-start", "data-start-time", "data-timezone", "class"}
VOID = set("area base br col embed hr img input link meta param source track wbr".split())

class Node:
    def __init__(self, tag, attrs, parent=None):
        self.tag, self.attrs, self.parent = tag, attrs, parent
        self.children = []

    def walk(self):
        yield self
        for child in self.children:
            if isinstance(child, Node):
                yield from child.walk()

    def words(self):
        return " ".join((" ".join(c.words() if isinstance(c, Node) else c for c in self.children)).split())

class Tree(HTMLParser):
    def __init__(self):
        super().__init__()
        self.root = self.here = Node("document", {})
        self.skip = ""

    def handle_starttag(self, tag, attrs):
        if self.skip:
            return
        if tag in {"script", "style"}:
            self.skip = tag
            return
        node = Node(tag, {k: v for k, v in attrs if (k in ATTRIBUTES or k.startswith("data-")) and v is not None}, self.here)
        self.here.children.append(node)
        if tag not in VOID:
            self.here = node

    def handle_endtag(self, tag):
        if self.skip:
            if tag == self.skip:
                self.skip = ""
            return
        at = self.here
        while at.parent is not None:
            if at.tag == tag:
                self.here = at.parent
                break
            at = at.parent

    def handle_data(self, data):
        if not self.skip and data.strip():
            self.here.children.append(data)

def map_data(node):
    parts = urlsplit(node.attrs.get("href", ""))
    if node.tag != "a" or parts.hostname not in {"maps.google.com", "www.google.com", "google.com"}:
        return None
    if parts.path.rstrip("/") not in {"/maps", "/maps/search"}:
        return None
    query = parse_qs(parts.query)
    return node.words(), (query.get("query") or query.get("q") or [""])[0].strip()

def extract(html, inspect=False):
    root = Tree()
    root.feed(html)
    nodes = list(root.root.walk())
    season = re.search(r"\b(20\d{2})\s*[-–/]\s*(20\d{2})\b", root.root.words())
    schedule_at = next(i for i,n in enumerate(nodes) if n.tag in {"h2","h3"} and n.words().lower() == "game schedule")
    headings = [n for n in nodes[schedule_at+1:] if n.tag == "h2" and OPPONENT.fullmatch(n.words())]
    if inspect and headings:
        at = headings[0]
        trail = []
        while at and len(trail) < 8:
            tokens = list(at.walk())
            if sum(node is not headings[0] and node in headings for node in tokens) > 1:
                break
            keys = {key for node in tokens for key in node.attrs}
            trail.append({"tag":at.tag, "class":at.attrs.get("class","")[:100], "attributes":sorted(keys)[:50],
                          "headings":[[node.tag, node.words()[:100]] for node in tokens
                                      if node.tag in {"h1","h2","h3","h4","time"}][:10]})
            at = at.parent
        print(json.dumps({"first_game_dom":trail}, ensure_ascii=False))
    ids = set(headings)
    previous_month, year = 0, int(season[1]) if season else None
    games = []
    for head in headings:
        row = head.parent
        while row:
            contents = list(row.walk())
            if sum(n in ids for n in contents) > 1:
                break
            day_labels = [n.words() for n in contents if n.tag == "h1"]
            month = next((MONTHS[s.lower()] for s in day_labels if s.lower() in MONTHS), None)
            day = next((int(s) for s in day_labels if s.isdecimal() and 1 <= int(s) <= 31), None)
            clocks = [n.words() for n in contents if n.tag == "h3" and (CLOCK.fullmatch(n.words()) or SCORE.fullmatch(n.words()))]
            if month and day and clocks:
                if year and month < previous_month:
                    year += 1
                previous_month = month
                venue, address = next((v for n in contents if (v := map_data(n))), (None, None))
                if venue and venue.lower() in {"tbd", "tba"}:
                    venue, address = None, None
                result = SCORE.fullmatch(clocks[0])
                clock = None if result or clocks[0].lower() == "tbd" else clocks[0]
                if year and season and year <= int(season[2]):
                    event_date = date(year, month, day).isoformat()
                else:
                    event_date = f"{month:02}-{day:02}"
                meta = {(key, v) for n in contents for key,v in n.attrs.items()
                        if ((key in {"data-game-id", "data-event-id", "data-venue-id", "data-location-id", "data-rink-id"} and v.isdigit())
                            or (key in {"datetime", "data-start", "data-start-time"} and re.fullmatch(r"[\d+Z: .T-]{4,40}", v))
                            or (key == "data-timezone" and re.fullmatch(r"[A-Za-z_]+/[A-Za-z_]+", v)))}
                games.append(dict(date=event_date, clock=clock, opponent=OPPONENT.fullmatch(head.words())[1],
                                  score=(list(result.groups()) if result else None), practice=bool(re.search(r"\(Practice\)", row.words(), re.I)), venue=venue,
                                  map_query=address, attributes=dict(sorted(meta))))
                break
            row = row.parent
    if headings and len(games) != len(headings):
        raise ValueError(f"Unrecognized game rows ({len(games)} of {len(headings)}); inspect source.")
    return games

class SameTeamOnly(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if newurl.rstrip("/") != req.full_url.rstrip("/"):
            raise ValueError("Unexpected team games redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)

def read(source):
    if source.startswith("https://"):
        url = urlsplit(source)
        host = url.hostname or ""
        if (not re.fullmatch(r"/team/[1-9][0-9]*/games/?", url.path) or url.port not in (None, 443)
              or url.username or url.password or url.query or url.fragment or "." not in host
              or not re.fullmatch(r"[a-zA-Z0-9.-]+", host) or host.endswith((".local", ".internal", ".localhost"))):
            raise ValueError("Expected a public HTTPS Crossbar team games page")
        try:
            ipaddress.ip_address(host)
        except ValueError:
            pass
        else:
            raise ValueError("Expected the public association hostname")
        with build_opener(SameTeamOnly()).open(Request(source), timeout=10) as response:
            if response.getheader("Content-Type","").split(";")[0] != "text/html":
                raise ValueError("Unexpected response type")
            data = response.read(2_000_001)
    else:
        with open(source, "rb") as file:
            data = file.read(2_000_001)
    if len(data) > 2_000_000:
        raise ValueError("Oversized schedule")
    return data.decode("utf-8")
if __name__ == "__main__":
    for source in [arg for arg in sys.argv[1:] if arg != "--inspect"] or ["https://www.shawhockey.org/team/255707/games","https://www.shawhockey.org/team/255714/games"]:
        games = extract(read(source), inspect="--inspect" in sys.argv)
        print(json.dumps({"source":source, "count":len(games), "dated_practices":sum(g["practice"] for g in games),
                          "finals":sum(g["score"] is not None for g in games),
                          "unknown_unscored_times":sum(g["clock"] is None and g["score"] is None for g in games),
                          "no_venue":sum(not g["venue"] for g in games),
                          "provider_attributes":sorted({a for g in games for a in g["attributes"]}),
                          "december5and6":[g for g in games if g["date"].endswith(("12-05","12-06"))]}, ensure_ascii=False))
