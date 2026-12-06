#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
if [[ $# -gt 1 || ( $# -eq 1 && ! "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ) ]]; then
  echo "Usage: Publish.command [vMAJOR.MINOR.PATCH]" >&2
  exit 2
fi
export EXPECTED_TAG="${1:-${EXPECTED_TAG:-}}"
node --test ./*.test.mjs

# Deploy uses the existing Wrangler session or prompts for sign-in if necessary.
npx --yes wrangler@4.171.0 deploy --config wrangler.jsonc

origin=https://icemicetv.bradytachy.com
echo "Checking the public Venue guide, Scores and release assets..."
for ((attempt=1; attempt<=18; attempt++)); do
  if node check-production.mjs "$origin"; then
    exit 0
  fi
  if ((attempt < 18)); then sleep 5; fi
done
echo "Cloudflare accepted the upload, but the public website failed its checks." >&2
exit 1
