"""Check the public final used by the score smoke test. Log field names only."""
import json
from urllib.request import Request, urlopen

url = "https://gamesheetstats.com/api/useBoxScore/getGameStats/17096/games/3224064"
request = Request(url, headers={"Accept": "application/json", "User-Agent": "IceMiceTV-public-score-check"})
with urlopen(request, timeout=20) as response:
    payload = json.load(response)
game = payload.get("data", payload)
print("Box score fields:", sorted(game))
for key in ("visitor", "home"):
    side = game[key]
    print(key, "fields:", sorted(side))
    roster = side.get("roster", {})
    print("Roster groups:", sorted(roster))
    for group in ("players", "goalies"):
        members = roster.get(group) or []
        if members:
            print(group, "fields:", sorted(members[0]))
print("Box score tables:", sorted(game.get("tables") or {}))
