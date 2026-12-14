#!/bin/zsh
# Builds dist/Harbor-iOS.ipa without a signature, for AltStore, SideStore and Sideloadly, which sign it themselves.
set -e
cd "$(dirname "$0")/.."
xcodebuild -quiet -project Harbor.xcodeproj -scheme Harbor -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/ipa CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
stage=$(mktemp -d)
mkdir -p dist $stage/Payload
# The lock screen extension shares a keychain group with the app, which sideloading tools can't sign, so it stays out.
# Install with ./install.sh to have it. The app is the same otherwise.
rsync -a --exclude /Harbor.app/Extensions build/ipa/Build/Products/Release-iphoneos/Harbor.app $stage/Payload/
# Debug info names the folders of the Mac that built it.
strip -S $stage/Payload/Harbor.app/Harbor
(cd $stage && zip -qry Harbor-iOS.ipa Payload)
mv -f $stage/Harbor-iOS.ipa dist/
ls -l dist/Harbor-iOS.ipa
