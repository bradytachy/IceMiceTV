# IceMiceTV in a browser

The public address is `https://icemicetv.bradytachy.com` after the first Cloudflare deployment. Open **Venue guide** to search rinks, save a venue, and open the official LiveBarn players in windows A and B. Sign in directly with LiveBarn using your own subscription. The Mac app also supports both players in one fullscreen window.

Open **Scores** to find a team by name, division or competition. Choose a registration to view its GameSheet schedule, finals and published box scores. **Save registration** remembers the team in this browser. To group another tournament with that team, choose the registration, select the existing favorite under **Save registration to**, and save. Use **Competition** to switch between its registrations. GameSheet controls which goalie details a league publishes. The Mac app provides its native per-final goalie summary.

## Publish on the domain

From the repository root on a Mac with Node.js and npm, run:

```sh
/bin/bash Web/Publish.command
```

Approve Cloudflare's browser sign-in using the account that manages `bradytachy.com`. The command tests and deploys the Worker, attaches the single custom hostname, then checks its public HTTPS version. Cloudflare manages the DNS entry and certificate for that hostname. Wrangler prompts if an existing custom-domain record conflicts. Check which service owns that record before replacing it.

## How a Mac release reaches the web

The Worker checks the latest published GitHub release and requires both the Mac ZIP and checksum. It serves the venue guide, mascot, catalog and team directory from that release's Git tag. Each page pins its asset URLs and Mac download to the same version. Refresh the page after a Mac release to get the new version. The edge briefly caches release discovery and can use the last successful result if GitHub is unavailable.

No GitHub token or deployment secret is used at runtime. A change to files under `Web/` requires a Worker deployment. Publishing a Mac release with the existing web asset layout updates the hosted guide automatically. Native Swift screens require their own browser implementation.

The hostname's `/version.json` endpoint reports the active tag and GitHub release. Run `node --test Web/*.test.mjs` to exercise release selection, the browser guide and Scores integration.
