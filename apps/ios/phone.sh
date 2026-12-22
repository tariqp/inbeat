#!/bin/bash
# Puts inbeat on your own iPhone with a free Apple account, signed in to the server on this Mac,
# or with INBEAT_SERVER=https://… for a server elsewhere.
#   apps/ios/phone.sh <team ID> [bundle ID]
# Needs: the server running (npm run dev), and the phone on the same network and known to Xcode.
# A free account has no Sign in with Apple, and the app stops opening after 7 days: run this again.
set -euo pipefail
team=${1:?Give your team ID, see Xcode › Settings › Accounts}
bundle=${2:-com.tarikpelko.inbeat}
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

xcodegen generate --quiet
cp Inbeat/Inbeat.entitlements "$work/free.entitlements"
/usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.applesignin' "$work/free.entitlements"

xcrun devicectl list devices --json-output "$work/devices.json" >/dev/null
phone=$(node -p '
  const { devices } = JSON.parse(require("fs").readFileSync(process.argv[1])).result;
  devices.find((d) => d.hardwareProperties.deviceType === "iPhone" && d.hardwareProperties.reality !== "simulated")?.hardwareProperties.udid ?? ""
' "$work/devices.json")
[ -n "$phone" ] || { echo "No iPhone found. Connect it and unlock it."; exit 1; }

echo "Building…"
xcodebuild build -quiet -project Inbeat.xcodeproj -scheme Inbeat -destination "platform=iOS,id=$phone" \
  -derivedDataPath build -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" PRODUCT_BUNDLE_IDENTIFIER="$bundle" CODE_SIGN_ENTITLEMENTS="$work/free.entitlements"
xcrun devicectl device install app --device "$phone" build/Build/Products/Debug-iphoneos/Inbeat.app >/dev/null

# Another server: set INBEAT_SERVER. You then sign in inside the app, with a code made there by invite.ts.
if [ -n "${INBEAT_SERVER:-}" ] && [ -z "${INBEAT_TOKEN:-}" ]; then
  echo "Installed. Open inbeat, choose Enter your server, and enter $INBEAT_SERVER and a sign-in code from it."
  echo "If the app does not open: Settings › General › VPN & Device Management › your account › Trust."
  exit
fi
server=${INBEAT_SERVER:-"http://$(scutil --get LocalHostName).local:3000"}
token=${INBEAT_TOKEN:-$(cd ../server && PUBLIC_URL=http://localhost:3000 node --env-file-if-exists=.env src/dev-token.ts)}
open_app() {
  xcrun devicectl device process launch --terminate-existing --device "$phone" \
    --environment-variables "{\"INBEAT_SERVER\":\"$server\",\"INBEAT_TOKEN\":\"$token\"}" "$bundle" >"$work/launch.txt" 2>&1
}
# One try at a time: each failed one shows a message on the phone.
until open_app; do
  if grep -q "explicitly trusted" "$work/launch.txt"; then
    echo "Installed, but the phone does not trust your account yet. Keep the app, and on the phone open"
    echo "Settings › General › VPN & Device Management › your account › Trust."
  else
    echo "Installed, but it did not open. Is the phone unlocked?"
    grep -m1 "NSLocalizedFailureReason" "$work/launch.txt" || true
  fi
  read -rp "Press Return to try again. " || exit 1
done
echo "inbeat is running on your phone."
