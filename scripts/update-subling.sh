#!/bin/zsh
# Brings Harbor's copy of Subling's web code (Harbor/Subling/SublingWeb) up to date.
# Usage: scripts/update-subling.sh <path to Subling>
#
# Builds it in a folder of its own (nothing is written in the Subling project), copies it whole and unchanged, and
# notes the commit in Harbor/Subling/README.md. The five Swift files in Harbor/Subling/Runtime carry Harbor's own
# edits, so they are not touched: the script says which of them changed in Subling since the last copy.
set -e
[ -n "$1" ] || { echo "Usage: $0 <path to Subling>" >&2; exit 1 }
from="${1:a}"
here="${0:a:h:h}/Harbor/Subling"
[ -f "$from/scripts/build.mjs" ] || { echo "There is no Subling at $1" >&2; exit 1 }
command -v node > /dev/null || { echo "Node is needed to build Subling's web code" >&2; exit 1 }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
SUBLING_DIST="$work" node "$from/scripts/build.mjs" mac
web="$work/mac/Web"
[ -f "$web/mac/app.json" ] && [ -f "$web/ios/engine.html" ] || { echo "The build is not complete" >&2; exit 1 }

# What Harbor leans on (SublingOverlay.swift, SublingHarborScript.swift, Made/SublingEars.swift, SublingPages.swift).
for need in ios/app.json ios/shim.js ios/ios-content.js ios/ios-ears.js mac/overlay.html mac/mpv-glue.js content/made.js content/made-lines.js \
            popup/popup.html home/home.html library/library.html cards/cards.html reader/reader.html options/options.html; do
  [ -f "$web/$need" ] || { echo "Subling no longer has $need, which Harbor uses" >&2; exit 1 }
done

rm -rf "$here/SublingWeb"
cp -R "$web" "$here/SublingWeb"
cp "$from/LICENSE" "$here/SublingWeb/LICENSE"

was="$(perl -ne 'if (/commit `([0-9a-f]+)`/) { print $1; exit }' "$here/README.md")"
now="$(git -C "$from" rev-parse --short=7 HEAD)"
version="$(perl -ne 'if (/"version":\s*"([^"]+)"/) { print $1; last }' "$from/package.json")"
perl -pi -e "s/commit \`[0-9a-f]+\`, version [0-9.]+[0-9]/commit \`$now\`, version $version/" "$here/README.md"
echo "Subling $version, $now (was $was)"
[ -z "$(git -C "$from" status --porcelain -- src ios/web mac/web)" ] || echo "Note: that project has changes which are not committed; they are in this copy too."

runtime=(ios/Subling/Runtime/SublingRuntime.swift ios/Subling/Runtime/StorageStore.swift ios/Subling/Runtime/WebScheme.swift
         ios/Subling/Runtime/NetBridge.swift ios/Shared/JSONValue.swift)
changed="$(git -C "$from" diff --stat "$was" HEAD -- $runtime 2>/dev/null || true)"
if [ -n "$changed" ]; then
  echo "Bring these over by hand, keeping the lines marked Harbor: (git -C \"$from\" diff $was HEAD -- <file>)"
  echo "$changed"
else
  echo "The Swift runtime files did not change."
fi
