#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
node --test ./*.test.mjs

# Wrangler uses Cloudflare's browser sign-in and installs the custom domain.
wrangler=(npx --yes wrangler@4.171.0)
if [[ -z "${CLOUDFLARE_API_TOKEN:-}" ]]; then
  "${wrangler[@]}" login
fi
"${wrangler[@]}" deploy --config wrangler.jsonc

origin=https://icemicetv.bradytachy.com
echo "Waiting for HTTPS on $origin..."
for ((attempt=1; attempt<=12; attempt++)); do
  if version="$(curl --silent --fail --connect-timeout 4 --max-time 8 "$origin/version.json" |
      node --input-type=module -e '
        try {
          let body = "";
          for await (const chunk of process.stdin) body += chunk;
          const {tag, release} = JSON.parse(body);
          if (!/^v\d+\.\d+\.\d+$/.test(tag) ||
              release !== "https://github.com/bradytachy/IceMiceTV/releases/tag/" + tag) process.exit(1);
          console.log(tag);
        } catch { process.exit(1); }
      ')"; then
    printf 'Live at %s with IceMiceTV %s\n' "$origin" "$version"
    exit 0
  fi
  sleep 5
done
echo "Cloudflare accepted the deployment. HTTPS verification is still pending at $origin/version.json." >&2
exit 1
