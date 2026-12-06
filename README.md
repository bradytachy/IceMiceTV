<img src="Resources/web/mascot.png" alt="Ice Mice hockey mascot" width="96">

# IceMiceTV by BR4DY

Watch two LiveBarn games in one fullscreen window on your Mac. Choose either feed from the worldwide venue guide, or open **Scores** to look up a finished game on GameSheet while both players stay tuned.

**[Download IceMiceTV 1.6.0 for Apple Silicon](https://github.com/bradytachy/IceMiceTV/releases/download/v1.6.0/IceMiceTV-1.6.0-macOS.zip)** · [Install on your Mac](#install-on-your-mac) · [SHA-256 checksum](https://github.com/bradytachy/IceMiceTV/releases/download/v1.6.0/IceMiceTV-1.6.0-macOS.zip.sha256) · [Source code for 1.6.0](https://github.com/bradytachy/IceMiceTV/tree/v1.6.0) · [Release notes](docs/releases/v1.6.0.md)

[Browser edition and custom-domain setup](Web/README.md)

## Fullscreen layouts

Watch hockey and basketball at the same time. Select a thumbnail to see the full screenshot.

| Stacked | Side by side |
| --- | --- |
| [![IceMiceTV fullscreen with a hockey game above a basketball game](docs/screenshots/stacked.webp)](docs/screenshots/stacked.webp) | [![IceMiceTV fullscreen with hockey on the left and basketball on the right](docs/screenshots/side-by-side.webp)](docs/screenshots/side-by-side.webp) |

## Before you start

You need an Apple Silicon Mac (M-series), macOS 12 or later, and an internet connection. Streaming requires your own LiveBarn subscription. Anyone can browse published GameSheet scores without signing in. To check your Mac, open ** → About This Mac** and look for **Chip**.

For two simultaneous games, plan on using both viewing slots on **LiveBarn Premium**. Basic allows one device. Each IceMiceTV pane opens an official LiveBarn player. LiveBarn can ask the second pane to sign in or end a session when another tab or device starts watching. [Compare plans](https://www.livebarn.com/pricing) · [LiveBarn viewing FAQ](https://www.livebarn.com/faqs)

## Install on your Mac

1. Download the Mac ZIP above and double-click it in Finder. Open the extracted **IceMiceTV** folder.
2. **First installation:** drag **IceMiceTV.app** into **Applications**, then double-click it. The native guide and players work without Terminal or a separate Python installation.
3. **Upgrading from a 0.x build:** quit IceMiceTV and double-click **Install-IceMiceTV.command** in the extracted folder. It installs in your home Applications folder and cleans up recognized legacy account files and player data. This installer uses Apple’s Command Line Tools. If macOS prompts for them, finish the installation and run the installer again.

If you installed an earlier version in your home Applications folder, double-click **Install-IceMiceTV.command** in the extracted folder. It quits the running app, installs and opens the new version, then moves the previous copy to Trash. If you installed in the system Applications folder, quit the app and replace that copy in Finder.

This community build is ad hoc signed and has no Apple notarization. If macOS blocks opening it, make sure the download came from this repository and follow Apple’s instructions for approving that individual app. [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445)

## Watch your first two games

1. In **Guide**, type a venue, surface, or city. Use **Country**, **Region**, or **Sport** to narrow the list. Click a venue’s surface count to see the available feeds.
2. Click **Play on rink A** beside your first surface. Enter your own credentials on LiveBarn’s sign-in page when prompted.
3. Return to **Guide** and choose **Play on rink B** beside the second surface. You can also choose a surface directly from either pane in **Watch**. If the second player requests its own login, choose **Sign In for This Rink** and complete the provider prompt.
4. Choose **Full Screen** or press **Control–Command–F**. Press **Esc** to return. Use **Layout → Automatic**, **Stacked**, or **Side by Side** to fit your display. The layout shortcuts work in fullscreen too.

| While watching | How |
| --- | --- |
| Hear one game | Mute the other pane before going fullscreen. |
| See the scoreboard and penalties | Click **GameSheet** or press **⌘1** for rink A or **⌘2** for rink B. Details depend on the game and feed. |
| Change the layout in fullscreen | Press **⌥⌘0** for Automatic, **⌥⌘1** for Side by Side, or **⌥⌘2** for Stacked. |
| Put both games on a TV | Connect the Mac to the TV with HDMI, move the window onto that display, and enter fullscreen. |
| Get back to a venue | Click **☆ Save** in Guide, then use the **Favorite venues** filter. |

## Find the rink for a favorite team

1. In **Scores**, add a **Team** favorite or edit one you already follow. Its GameSheet team link covers that registration. To follow games at other tournaments too, paste the team's public **Crossbar** club schedule and select the club's time zone. On a Crossbar club site, open the team and copy the address of its **Games** page (typically `/team/123/games`).
2. In **Watch**, select **Rink A** or **Rink B**, then click the team's button. The picker shows the opponent, published game time and venue for a live game or the next scheduled game within four weeks. A game with a scheduled start may stay in the picker during its first 90 minutes. The **Live** label requires a published live status.
3. If the schedule identifies a single live sheet, it is selected for you. Click **Play on A** or **Play on B** to tune that pane. For a short location such as “Sun Prairie,” Scores and Watch show the full arena name when the catalog identifies it. If the schedule leaves the sheet open, select one in Watch and check **Remember this sheet for this team** before clicking Play. Watch will preselect it the next time that team has an unspecified sheet at the same arena. A sheet named on the schedule takes priority. **Search all rinks** opens the full catalog. The other pane can keep playing while you look.

Any team favorite can use this workflow. Club schedule links are optional and saved on your Mac. Automatic full-season lookup supports public Crossbar team games pages. Coverage at each venue depends on its published schedule and LiveBarn feeds.

## Find a final score

Open **Scores** to see each favorite team’s next published matchup, game time and venue above its recent finals. Open the schedule source to verify a listing. Favorite leagues and tournaments show recent completed games. On first use, you’ll see a blank league and tournament search. Search for a league or tournament to browse its results, or use **Open Link…** with a public GameSheet link.

To follow a team by name, choose **Add Favorite… → Team → Find My Team…**. Type the club name. Add a division such as `Peewee A` or `Squirt B` to narrow the list. Compare the team, division and competition, select the matching row, then choose **Use This Team → Add Favorite**. You can change its display name before saving.

The name finder includes teams from recent published tournament schedules. Its bundled directory works offline. IceMiceTV checks for an updated directory up to once a day when you open the finder online. If your team is missing, click **Choose Competition…**, open its league or tournament, and search within that season. You can also paste a known GameSheet link. For regular-season results, save the registration in your league’s season. A tournament favorite shows games for that tournament. [Browse GameSheet](https://www.gamesheetinc.com/stats)

For a club team that enters multiple tournaments, save the team once. On its Scores card choose **Competitions… → Link competition…** and find the new registration. Check the division and the suggested opponent/start-time matches from your public Crossbar schedule, then select **Link registration**. You can confirm a registration manually when the schedule is incomplete. **Competitions…** also opens and unlinks individual registrations. Recent finals and the next matchup use your confirmed registrations.

Beside each recent final, Scores shows published shots for and against, the breakdown by period, and the team's saves and save percentage when the shot count and final support that calculation. Goalie rows show the public name or jersey, decision, minutes and on/off times when available. Individual shots faced, goals against, saves and save percentage appear when the box score supplies the individual figures. Each goalie gets a separate line in a shared-net game. Some scorekeepers only publish team totals or omit shots entirely.

Saved teams appear at the top of the Mac’s **Guide** and on the **Scores** tab. Open a team from the Guide to see its GameSheet results. In Scores, select a completed game to open its box score, or use **Edit…** to change or remove a favorite. Removing the last favorite returns Scores to search.

To follow a team at a particular rink, click **Finals** in that player's header. **Recent finals** shows up to three results for the linked team, including away games. Use **Rink A** or **Rink B** in Scores to switch between them. Both Sun Prairie Ice Arena surfaces start with Sun Prairie’s Groundhog Games results. Milwaukee’s Wilson Park Ice Arena starts with SHAW Pee Wee in that tournament.

For any other surface, choose **Link Team…**, enter the name as it appears on GameSheet, and paste the season or tournament link. Add the division if two teams use the same name. Use **Change Team…** when your team changes seasons or a different team takes the ice. **Team Games** opens the team's results on GameSheet. The browser dashboard also has shortcuts for game scores and the Sun Prairie tournament.

## Venue coverage

The guide includes all **2,382 venues and 4,663 surfaces** from the December 5, 2026 catalog snapshot across the United States, Canada, Sweden, Mexico, Israel, and China. The guide includes inactive and upcoming listings, so a listed surface may have no live video. LiveBarn controls availability, blackouts and venue access codes. [Check a venue on LiveBarn](https://www.livebarn.com/venue-search)

## If a stream doesn’t start

- **One game works and the other asks for a login.** Close any extra LiveBarn tabs or devices, check your subscription, then use **Sign In for This Rink** in the waiting pane. Restarting IceMiceTV starts a fresh LiveBarn session.
- **A player is blank or needs a venue code.** Choose **View → Show Full Player Page** to see the provider message or enter the code. After resolving it, choose that menu item again or click **Retry** on the pane.
- **Both games appear loaded.** Use **IceMiceTV → Check Both Selected Feeds** to check whether video frames are advancing in both players. The check uses the feeds you already selected.
- **You want the guide in a browser.** Choose **IceMiceTV → Open web dashboard on this Mac**. **Share guide on home Wi-Fi** also lets devices on that network browse and tune the Mac’s panes. Choose **Stop web dashboard** when finished. The optional dashboard uses Apple’s Command Line Tools and port 8741.

## Privacy

Sign in directly with LiveBarn in the app. Both panes share a temporary WebKit session that ends when you quit. IceMiceTV does not read, autofill, save or ship an email address or password. Favorites, the layout choice and rink-to-team selections are stored on your Mac. Scores uses a separate temporary session to request public results from GameSheet. The optional dashboard shares venue data and controls for selecting a feed. Video and sign-in stay in the Mac’s player.

## Build or refresh the catalog

On an Apple Silicon Mac, install Apple’s Command Line Tools with `xcode-select --install`. From a checkout of this repository, run `./build.sh` and open `build/IceMiceTV.app`. To create the downloadable ZIP, run `./package.sh`. It writes the signed release to `dist/`.

A normal build uses the included catalog. To refresh the snapshot from LiveBarn, run `python3 catalog.py` and rebuild. Updates use the venue directory and do not require a subscriber login.

Run `./Tests/run-favorites-checks.sh` from a Mac checkout to check the team finder, Guide shortcuts and Scores layout. Add `--live` to verify team links and recent finals against public GameSheet data.

Run `./Tests/run-watch-checks.sh` to test team schedule selection and rink matching. Add `--live` to check the public schedule sources.

To check the rink scores feature, run `./Tests/run-score-smoke.sh --fixture` for the four sample tournament results, then `./Tests/run-score-smoke.sh` to check the public GameSheet service from your Mac.

IceMiceTV is an independent community viewer. LiveBarn provides the players, account service and streams. GameSheet supplies game details on supported feeds. The project drew inspiration from [LivebarnScrape](https://github.com/kineticman/LivebarnScrape).

## License

Copyright © 2026 BR4DY. The original IceMiceTV code, including version 1.0.0, is licensed under the GNU General Public License version 3 only (`GPL-3.0-only`). You may use, modify, and redistribute the code under the [full license terms](LICENSE).

LiveBarn streams and venue data, GameSheet content, and third-party names and logos remain subject to their respective owners’ terms.
