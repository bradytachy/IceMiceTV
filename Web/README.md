# IceMiceTV in a browser

Open the [browser edition](https://icemicetv.bradytachy.com/) and use the same Guide, Watch and Scores navigation as on the Mac.

**Watch** has Rink A and Rink B. Choose a surface from the guide or either pane. Automatic, Side by Side and Stacked layouts and both rink selections are saved in this browser. Open each LiveBarn player using your subscription. LiveBarn requires a top-level player window. Playback and audio controls are in that window. Full Screen expands the browser board.

**Scores** opens to favorite-team cards with the next scheduled game, recent finals and links to official box scores. Public GameSheet data supplies scores and any available shots and goalie totals. If the data feed is unavailable, each saved registration shows GameSheet’s official team-filtered scoreboard and a direct link to the box scores. Find Scores and Add Favorite open the team directory. Select a team and save its registration. To group another competition with an existing team, select its registration and choose the favorite under Save registration to. All Games opens a registration and its official schedule. Browser favorites are stored on this device.

## Publish on the domain

From the repository root on a Mac with Node.js and npm, run this command.

```sh
/bin/bash Web/Publish.command
```

Wrangler uses your existing Cloudflare session and prompts for sign-in when needed. The publisher deploys the Worker, then loads the public guide, Scores, scripts, styles, mascot, catalog and team directory. It reports success after the pages and their data agree on the release. Cloudflare manages the DNS entry and certificate for that hostname. Wrangler prompts if an existing custom-domain record conflicts. Check which service owns that record before replacing it.

## How a Mac release reaches the web

Cloudflare includes a complete, tagged v1.5.0 guide and team directory in the Worker deployment. A first visit can display that version immediately. The Worker checks for a newer stable GitHub release in the background. Before switching, it verifies the uploaded Mac ZIP and checksum are present, loads the tagged guide and fetches its browser assets and team data. Failed lookups leave the last working version available. Each page links to assets and a Mac download for its own version.

The files in `Web/public/bundled/v1.5.0` come from the same tag as the Mac app. The guide template is `Resources/web/index.html`, the catalog and teams are from `Resources/data`, and the remaining files are from `Resources/web`.

No GitHub token or deployment secret is used at runtime. A change to files under `Web/` requires a Worker deployment. Publishing a Mac release with the existing web asset layout updates the hosted guide automatically. Native Swift screens require their own browser implementation.

`node Web/check-production.mjs` checks the public site. GitHub Actions also renders the public guide and a selected team in Chromium. The `/version.json` endpoint reports the active tag. Run `node --test Web/*.test.mjs` to exercise release selection, the browser guide and Scores integration.
