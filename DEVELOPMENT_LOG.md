# IceMiceTV development log

## December 6, 2026 — Production Worker recovery

- **Design authority:** installed macOS v1.5.0 (build 150), corresponding to tag `v1.5.0` at `a771abf`. The recovered website is a compatibility baseline, not the design to reproduce.
- **Git:** local `recovery/production-worker-v4`, based on `main` at `065b0cd`. No commit, push, deploy, or rollback in this phase. No native sources, tag assets, CI workflows, or routing configuration changed.
- **Cloudflare:** Worker `icemicetv`, deployment `d38ed8a7-c4c8-4537-be07-68c79f179eac`, created `2026-12-06T12:59:13.686521Z` via Wrangler. Version **4**, `0d2516cf-bb30-4e6d-82e3-fac5a9b7ccb5`, serves 100% of traffic. The public `/version.json` reports the **Mac/Guide release** (`v1.5.0`), not the Worker UUID.

### Source provenance and local changes

The historical Documents workspace and relevant Codex files did not contain a matching web tree. The original source was found in a preserved temporary browser-layout build workspace, not a Git checkout. Its deployment log names the active version. The build source map matches both the original `worker.mjs` and `scoreboard.mjs` byte for byte. Authorized Cloudflare script-content readback matched the preserved `worker.js` and a fresh local Wrangler 4.171.0 dry-run bundle. Bundle SHA-256: `8189126c96ac8f68d06593f03846d6c65c38be7cbea580df640372f59e0e06af`.

Recovered files:

- `Web/worker.mjs`, `Web/scoreboard.mjs` and `Web/scoreboard.test.mjs`.
- `Web/public/guide-watch.js`, `Web/public/shell.css`, `Web/public/watch.html`, and `Web/public/watch.js`.
- `Web/public/scores.html`, `Web/public/scores.css`, `Web/public/scores.js`, and `Web/scores.test.mjs`.
- `Web/check-live.mjs`, `Web/check-production.mjs`, and `Web/README.md`.

Added `.wrangler/` to `.gitignore` so the CLI's account cache and local state stay out of Git. No caches, logs, account configuration, historical files, or compiled assets were imported into the worktree. The byte-exact Cloudflare module readback is in local Git metadata only, outside the tracked tree. The private handoff remains excluded and untracked.

### Verification and rollback

- **Passed:** all 14 web unit tests and the shared Guide JavaScript checks. The recovered tests cover pinned releases, selective team finals, missing data versus zero, team registration grouping, and the official ticker fallback.
- **Passed:** the offline Chromium journey using a preinstalled headless browser. It rendered the Guide, populated both Watch panes, exercised the chooser and stacked layout, and opened the selected Scores registration widget URL. It did not verify third-party widget rendering or subscriber playback.
- **Passed:** the production HTTP smoke test. A separate comparison of **18 local/production responses** matched status and body bytes: Guide, Watch, Scores, viewer/version metadata, browser and tagged assets, and two API samples. The team and box-score samples both returned **503**, which is an existing production limitation, not a successful data check. The current public smoke does not establish healthy GameSheet data.
- **Rollback target:** Cloudflare version **4** above is a verified record of the current baseline, not a rollback that was exercised. Before an authorized future publish, recheck that version is still available and the targeted Worker/domain is IceMiceTV only. If needed, select that exact version under the Worker's Deployments tab and verify Guide, Watch, Scores and provider-fallback behavior again. Rolling back will not fix the existing sampled 503s. The matching local source also provides a rebuild fallback if Cloudflare's retained version becomes unavailable.

### Native parity backlog — awaiting approval

1. **Capture the native reference.** Record Guide, Watch, and Scores from the installed app at comparable widths, including empty and populated states. Match the compact navy header, mascot and wordmark, segmented navigation, timings and spacing of the rink controls, and Scores card hierarchy. Validate browser desktop and mobile independently. Keep existing Guide coverage, filters, deep links and browser-saved selections.
2. **Guide and Watch.** Populate Guide team shortcuts using existing browser favorites. Retain independently persisted Rink A/B and all three layouts; approximate native auto-fit based on board dimensions instead of a fixed width breakpoint. Port schedule-to-rink matching for abbreviated venues and exact, ambiguous, or unavailable sheets. Remember only explicit team-and-arena choices; a named published sheet wins. Preserve manual search and the other rink on a late or failed lookup. Restore useful Finals and public GameSheet links where available. The official LiveBarn player remains external while framing is denied; fullscreen affects the Watch board, not the streams. Do not add controls that imply IceMiceTV can mute, tune or fullscreen external video.
3. **Scores and season tracking.** Use native-style Team and League/Tournament sections and add/edit/remove, public Open Link, and registration review flows. Keep next game above finals, with opponent, date, venue, source and box-score links. Diagnose the Worker 503s before depending on its current upstream; keep direct and official widget fallbacks. Add confirmed GameSheet registrations and optional public Crossbar schedules with club time zones; deduplicate exact IDs and unambiguous matchups, preserve rematches, and surface canceled, postponed, TBD, and conflicting games. Reuse the reconciled fixture in Watch. Preserve existing browser storage keys or explicitly test migrations.
4. **Goalie details.** Keep team and individual numbers separate. Display published per-period shots and per-goalie shots faced, saves, goals against, save percentage, shutouts, minutes and decisions when available. Distinguish published zero, not published, and unavailable. Derive values only from compatible published inputs; never apportion team totals across goalies.

**Next:** review the verified recovery diff, then approve a small native-reference UI pass. Before deployment, add browser tests for migration, failed/partial feeds, ambiguous sheet selection, and schedule reconciliation. A future push and deployment require explicit authorization.