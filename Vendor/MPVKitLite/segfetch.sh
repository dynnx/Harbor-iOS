#!/bin/zsh
# Segmented (multi-connection) download of one large artifact, then verify + unzip.
name=$1; url=$2; sum=$3; parts=${4:-8}
cd "$(dirname "$0")"
[ -d "Frameworks/$name.xcframework" ] && exit 0
final=$(curl -sIL -o /dev/null -w '%{url_effective}' "$url")
size=$(curl -sIL "$url" | grep -i '^content-length' | tail -1 | tr -dc '0-9')
mkdir -p seg/$name; chunk=$(( (size + parts - 1) / parts ))
for i in $(seq 0 $((parts-1))); do
  from=$((i*chunk)); to=$((from+chunk-1)); [ $to -ge $size ] && to=$((size-1))
  ( for t in 1 2 3 4 5; do curl -sL --retry 3 -r $from-$to -o seg/$name/p$i "$final" && [ "$(stat -f%z seg/$name/p$i)" = "$((to-from+1))" ] && break; done ) &
done
wait
cat $(for i in $(seq 0 $((parts-1))); do echo seg/$name/p$i; done) > seg/$name.zip
if [ "$(shasum -a 256 seg/$name.zip | cut -d' ' -f1)" = "$sum" ]; then
  [ -d "Frameworks/$name.xcframework" ] || unzip -qo seg/$name.zip -d Frameworks
  rm -rf seg/$name seg/$name.zip; echo "seg ok $name"
else echo "seg FAILED $name ($(stat -f%z seg/$name.zip) of $size)"; fi
