# IceMiceTV in a browser

Open the [browser edition](https://icemicetv.bradytachy.com/) and use the same Guide, Watch and Scores navigation as on the Mac.

**Watch** has Rink A and Rink B. Choose a surface from the guide or either pane. Automatic, Side by Side and Stacked layouts and both rink selections are saved in this browser. Open each LiveBarn player using your subscription. LiveBarn requires a top-level player window. Playback and audio controls are in that window. Full Screen expands the browser board.

**Scores** opens to favorite-team cards with the next scheduled game, recent finals and links to official box scores. Public GameSheet data supplies scores and any available shots and goalie totals. If the data feed is unavailable, each saved registration shows GameSheet’s official team-filtered scoreboard and a direct link to the box scores. Find Scores and Add Favorite open the team directory. Select a team and save its registration. Use Competitions to switch or link registrations; existing registrations stay grouped under one favorite. All Games opens a registration and its official schedule. Browser favorites are stored on this device and appear on Guide and Watch.

To keep a club schedule handy, choose **Edit…** on its favorite and save a public HTTPS Crossbar team games link. Optionally save the club’s time zone, such as `America/Chicago`. **Club schedule** opens the official page directly. The hosted edition does not fetch Crossbar fixtures or use the saved time zone to reinterpret GameSheet times. An authorized feed is required before adding hosted import. Do not enter a private calendar subscription URL or credentials.

**Add Favorite…** searches the dated bundled directory by team name, division and competition. Hockey division spellings such as Peewee, Pee Wee and 12U are equivalent. Use **Show more registrations** for broad searches. The index is not a complete list of leagues or seasons: when a team is missing, open the official GameSheet directory or use **Enter a GameSheet team link…** with a public season team page or a season games link filtered to one team. After choosing a registration, save it to a new or existing favorite. To remove a favorite, remove its last registration under **Competitions…**.

Use **Show score ticker** under a team's recent finals to load the official GameSheet widget alongside the detailed rows. Choose a competition when more than one is linked. Each platform remembers the selection and expansion locally, and **Hide score ticker** unloads the widget. A favorite without an explicit preference opens the official ticker as a fallback if detailed scores cannot be loaded. The official schedule and box scores link remains available, and **Retry ticker** reloads only the selected widget. The browser cannot see into the official frame to tell a rendered ticker from a provider error page.

## Preview locally without publishing

On a Scores card, choose **Watch on Rink A** or **Watch on Rink B** for the next or live game. Watch suggests catalog matches from the published venue and sheet; confirm before changing your selection. If the venue is known but the schedule does not specify a sheet, you can remember a choice for that favorite and venue. A published sheet takes precedence. Use **Search all rinks** if a match is missing or ambiguous. Confirming changes the selected rink's official player link; it does not start or control external video.

Run `node Web/preview.mjs --demo` from the repository root, then open `http://127.0.0.1:8742/`. This loopback-only preview uses the bundled Guide and synthetic teams and games. Omit `--demo` for an unseeded preview with upstream feeds disabled, or give another port with `--port=8743`. Browser storage is separate per origin and port; the demonstration seeds an empty profile only. Stop with Control-C.

For a clean team-discovery preview, run `node Web/preview.mjs --port=8745` and open `http://127.0.0.1:8745/scores?add=1`. This uses the real bundled team directory, with no seeded teams or live score requests. The finder also uses the real directory in `--demo` mode; only the demo team's fixtures are synthetic.

## Publish on the domain

From the repository root on a Mac with Node.js and npm, run this command.

```sh
/bin/bash Web/Publish.command
```

Wrangler uses your existing Cloudflare session and prompts for sign-in when needed. The publisher deploys the Worker, then loads the public guide, Scores, scripts, styles, mascot, catalog and team directory. It reports success after the pages and their data agree on the release. Cloudflare manages the DNS entry and certificate for that hostname. Wrangler prompts if an existing custom-domain record conflicts. Check which service owns that record before replacing it.

## How a Mac release reaches the web

Cloudflare bundles the published v1.6.0 Guide and team directory, so the site can serve that exact release when GitHub is unreachable. The Worker checks for newer stable GitHub releases in the background. Before switching, it verifies the uploaded Mac ZIP and checksum are present, loads the tagged guide and fetches its browser assets and team data. Failed lookups retain the last verified release; stale older metadata cannot replace the bundled baseline. Each page links to assets and a Mac download for its own version. The Watch and Scores interface ships with the Worker itself; publishing a Mac release does not replace that interface.

The v1.5.0 snapshot is retained for older versioned URLs. The v1.6.0 bundle is copied byte for byte from its Git tag; do not replace it with the moving main-branch catalog. New releases provide their guide template from `Resources/web/index.html`, their catalog and teams from `Resources/data`, and the remaining guide assets from `Resources/web` at the release tag.

No GitHub token or deployment secret is used at runtime. A change to files under `Web/` requires a Worker deployment. Publishing a Mac release with the existing web asset layout updates the hosted guide automatically. Native Swift screens require their own browser implementation.

GitHub Actions checks and packages code without publishing or deploying it. After an authorized Mac release is published with both assets, an authorized operator can run `/bin/bash Web/Publish.command v1.6.0` from the approved checkout. This targets the existing `icemicetv` Worker; do not proceed if Wrangler shows a different account, Worker, or hostname or proposes a DNS change. The publisher waits for the expected tag; a failure after upload needs separate verification rather than a blind redeploy. Use `EXPECTED_TAG=v1.6.0 node Web/check-production.mjs` or manually dispatch **Check browser edition** with `expected_tag` after deployment. `/version.json` reports the active Mac/Guide tag, not the Worker version. `node --test Web/*.test.mjs` exercises release selection and the browser features.
