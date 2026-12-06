# v1.6.0 release runbook

These are separate steps. Run each only after its approval. Use the approved release checkout that includes the merged GameSheet catalog refresh, not an older branch or an uncommitted worktree. Upload the rebuilt ZIP and checksum from `dist/v1.6.0/catalog-refresh/`; the earlier artifacts in `dist/v1.6.0/` are retained but superseded. Neither set is committed to Git.

## 46. Publish source and Mac release

From the repository root with an authenticated `gh` session, confirm `origin` is `bradytachy/IceMiceTV`, `HEAD` is the approved release commit, and the local and remote **v1.6.0** tag and remote release do not exist. Recheck remote `main`; stop if its tip is not the reviewed `5411446` or is not an ancestor of `HEAD`. Verify the rebuilt ZIP against SHA-256 `9032ea1b3936a7b3614633127b15b3b699179cecd11d6c9af713f2ef40db8c8e` before sending it.

```sh
git status --short --branch
git ls-remote origin refs/heads/main refs/tags/v1.6.0
(cd dist/v1.6.0/catalog-refresh && shasum -a 256 -c IceMiceTV-1.6.0-macOS.zip.sha256)
git push origin HEAD:refs/heads/main
git tag -a v1.6.0 -m 'IceMiceTV 1.6.0' HEAD
git push origin refs/tags/v1.6.0
gh release create v1.6.0 --repo bradytachy/IceMiceTV --verify-tag --draft \
  --title 'IceMiceTV 1.6.0' --notes-file docs/releases/v1.6.0.md \
  dist/v1.6.0/catalog-refresh/IceMiceTV-1.6.0-macOS.zip \
  dist/v1.6.0/catalog-refresh/IceMiceTV-1.6.0-macOS.zip.sha256
gh release view v1.6.0 --repo bradytachy/IceMiceTV --json isDraft,tagName,assets
```

Confirm the draft has both assets, then publish it with `gh release edit v1.6.0 --repo bradytachy/IceMiceTV --draft=false --latest`. Verify the tag resolves to the approved commit and the published asset checksum matches. If interrupted, inspect the existing remote ref and draft before proceeding; never force-push or overwrite another release. The Mac Actions workflow builds artifacts only. Publishing the release may update the old Worker's selected Guide/download tag before step 47, but does not update its Watch or Scores code.

## 47. Deploy the approved browser Worker

Confirm the stable v1.6.0 release and both assets are public. Verify the authenticated Cloudflare context and the active deployment for `icemicetv`. Use the configured existing `icemicetv.bradytachy.com` hostname only. Stop if Wrangler proposes a DNS change or targets another Worker/account. Record the active Worker version as the rollback target; version `0d2516cf-bb30-4e6d-82e3-fac5a9b7ccb5` was verified before release preparation.

```sh
/bin/bash Web/Publish.command v1.6.0
EXPECTED_TAG=v1.6.0 node Web/check-production.mjs
```

Record the new Cloudflare version ID and check the public Guide, both Watch selections and Scores/ticker fallback. An HTTP smoke pass does not validate provider playback or detailed GameSheet data. If critical checks fail after upload, record the failure and review the previous version before any authorized rollback. Cloudflare version rollback restores Worker code/assets; it may still discover the already published Mac tag.

## 48. Install the published Mac app

In a new empty staging directory, download the two public release assets, verify the checksum and run the included installer. Do not use isolated test preferences for the installed app. The installer verifies the signed app and upgrades the recognized prior bundle in the home Applications folder. Saved favorites and settings use the unchanged preference suite; the installer does not reset it.

```sh
stage=$(mktemp -d "${TMPDIR:-/tmp}/IceMiceTV-v1.6.0.XXXXXX") &&
cd "$stage" &&
gh release download v1.6.0 --repo bradytachy/IceMiceTV \
  --pattern 'IceMiceTV-1.6.0-macOS.zip' --pattern 'IceMiceTV-1.6.0-macOS.zip.sha256' &&
shasum -a 256 -c IceMiceTV-1.6.0-macOS.zip.sha256 &&
/usr/bin/ditto -x -k IceMiceTV-1.6.0-macOS.zip . &&
/bin/bash IceMiceTV/Install-IceMiceTV.command
```

Verify version 1.6.0, build 160, and that the existing favorites and layout are still present. The wrapper and package checks do not require upgrading the installed app during preparation.