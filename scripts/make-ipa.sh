#!/bin/zsh
# Builds dist/Pier-iOS.ipa without a signature, for AltStore, SideStore and Sideloadly, which sign it themselves.
set -e
cd "$(dirname "$0")/.."
xcodebuild -quiet -project Harbor.xcodeproj -scheme Harbor -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/ipa CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
stage=$(mktemp -d)
mkdir -p dist $stage/Payload
rsync -a build/ipa/Build/Products/Release-iphoneos/Harbor.app $stage/Payload/
# Debug info names the folders of the Mac that built it.
strip -S $stage/Payload/Harbor.app/Harbor $stage/Payload/Harbor.app/PlugIns/HarborWidgets.appex/HarborWidgets
(cd $stage && zip -qry Pier-iOS.ipa Payload)
mv -f $stage/Pier-iOS.ipa dist/
ls -l dist/Pier-iOS.ipa
