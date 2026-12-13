#!/bin/zsh
# Downloads one MPVKit artifact (resumable), verifies its checksum and unzips it.
name=$1; url=$2; sum=$3
cd "$(dirname "$0")"
[ -d "Frameworks/$name.xcframework" ] && exit 0
z="zips/$name.zip"
for try in 1 2 3 4 5 6; do
  curl -sL --retry 3 -C - -o "$z" "$url"
  if [ "$(shasum -a 256 "$z" | cut -d' ' -f1)" = "$sum" ]; then
    unzip -qo "$z" -d Frameworks && rm -f "$z" && echo "ok $name" && exit 0
  fi
  got=$(stat -f%z "$z" 2>/dev/null)
  echo "retry $name (try $try, $got bytes)"
done
echo "FAILED $name"; exit 1
