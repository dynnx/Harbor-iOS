#!/bin/zsh
# Makes a release of Pier for iPhone and iPad on GitHub.
#
#   scripts/release.sh beta   [version] [options]   # pre-release vX.Y.Z-beta.N
#   scripts/release.sh public [version] [options]   # release vX.Y.Z, marked latest
#
#   --prepare           only make everything here: version, dist/Pier-iOS.ipa and its copy, feeds. Nothing is committed or sent
#   --prepared          publish exactly the files the last --prepare made
#   --notes-file FILE   the release notes (--prepare keeps them in dist/release-notes.md for --prepared)
#   --dry-run           show the steps, change nothing
#
# Without --prepare or --prepared it does both, one after the other.
# beta:   the next beta of the current version (1.3.0-beta.1 -> 1.3.0-beta.2), or 1.(minor+1).0-beta.1 after a public one.
# public: the current beta without its suffix (1.3.0-beta.2 -> 1.3.0), or the next patch after a public one.
# Publishing commits the version, pushes only its tag, makes the GitHub release with the files, and pushes main last, so
# the README and the feeds never point at a file that isn't there yet.
# Anything that leaves this Mac needs HARBOR_RELEASE_OK=1, so nothing releases by accident.
set -euo pipefail
self=${0:A}
cd "${self:h}/.."

repo=dynnx/pier-ios
default_branch=main
asset=Pier-iOS.ipa
# The same file again under the app's earlier name: 1.3.2 and older look for it, and old links lead to it.
old_asset=Harbor-iOS.ipa
kept_notes=dist/release-notes.md
project=Harbor.xcodeproj
plist=Harbor/Resources/Info.plist
feeds=1

usage() { sed -n '2,17p' "$self" | sed 's/^# \{0,1\}//'; exit 2; }
die() { print -u2 "release: $*"; exit 1; }

channel="" wanted="" dry=0 notes_file="" mode=all
while (( $# )); do
  case $1 in
    beta|public) channel=$1 ;;
    --dry-run) dry=1 ;;
    --prepare|--prepared) [[ $mode == all ]] || usage; mode=${1#--} ;;
    --notes-file) shift; notes_file=${1:-} ;;
    -h|--help) usage ;;
    [0-9]*) wanted=$1 ;;
    *) usage ;;
  esac
  shift
done
[[ -n $channel ]] || usage
if (( ! dry )) && [[ $mode != prepare && ${HARBOR_RELEASE_OK:-} != 1 ]]; then
  die "refusing to release without HARBOR_RELEASE_OK=1 (or try --dry-run)"
fi

# Prints a step; runs it unless this is a dry run.
run() {
  print -r -- "+ ${(j: :)${(q-)@}}"
  (( dry )) || "$@"
}

# A check that stops a real run; a dry run only says so.
must() { if (( dry )); then print "warning: a real run stops here: $*"; else die "$*"; fi; }

# --- Versions -------------------------------------------------------------------------------------------------------
setting() { sed -n "s/^    $1: \"\\(.*\\)\"\$/\\1/p" project.yml | head -1; }
marketing=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
current=$(setting HARBOR_VERSION)
[[ -z $current || $current == '$(MARKETING_VERSION)' ]] && current=$marketing
[[ -n $marketing && -n $build ]] || die "MARKETING_VERSION / CURRENT_PROJECT_VERSION not found in project.yml"

pattern='^([0-9]+)\.([0-9]+)\.([0-9]+)(-beta\.([0-9]+))?$'
# A sortable key: betas sort before the public version of the same number.
vkey() {
  [[ $1 =~ $pattern ]] || die "not a version: $1"
  printf '%06d.%06d.%06d.%06d' $match[1] $match[2] $match[3] ${match[5]:-999999}
}
[[ $current =~ $pattern ]] || die "current version '$current' is not X.Y.Z or X.Y.Z-beta.N"
major=$match[1] minor=$match[2] patch=$match[3] betan=${match[5]:-}

if [[ -n $wanted ]]; then
  next=$wanted
  [[ $next =~ $pattern ]] || die "not a version: $next"
  [[ $channel == beta && -z ${match[5]:-} ]] && die "a beta version needs -beta.N"
  [[ $channel == public && -n ${match[5]:-} ]] && die "a public version has no -beta suffix"
elif [[ $mode == prepared ]]; then
  next=$current
elif [[ $channel == beta ]]; then
  if [[ -n $betan ]]; then next="$major.$minor.$patch-beta.$((betan + 1))"; else next="$major.$((minor + 1)).0-beta.1"; fi
else
  if [[ -n $betan ]]; then next="$major.$minor.$patch"; else next="$major.$minor.$((patch + 1))"; fi
fi
next_build=$((build + 1))
if [[ $mode == prepared ]]; then
  next_build=$build
  [[ $next == $current ]] || must "the project is at $current, not $next: run --prepare first"
  if [[ $channel == beta ]]; then [[ $next == *-beta.* ]] || die "$next is not a beta"
  else [[ $next != *-beta.* ]] || die "$next is a beta"; fi
elif [[ $next == $current && $mode == prepare ]]; then
  next_build=$build   # prepared before and not out yet: make it again
else
  [[ $(vkey $next) > $(vkey $current) ]] || die "$next is not newer than $current"
fi
[[ $next =~ $pattern ]]
next_marketing="$match[1].$match[2].$match[3]"
tag="v$next"
today=$(date +%Y-%m-%d)

print "Pier for iPhone: $current (build $build) -> $next (build $next_build), $channel, $mode"

files=(project.yml $project/project.pbxproj $plist)
(( feeds )) && files+=(altstore-beta.json) && [[ $channel == public ]] && files+=(altstore.json)

# --- Checks ---------------------------------------------------------------------------------------------------------
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  # A publish that broke off after making the tag may go on from there.
  [[ $mode == prepared && $(git rev-parse "refs/tags/$tag^{commit}") == $(git rev-parse HEAD) ]] || die "tag $tag already exists"
fi
# Changes that are not part of the release itself. After --prepare the version and the feeds are expected to differ.
allowed=()
[[ $mode == prepared || $next == $current ]] && allowed=(":(exclude)"${^files})
if [[ -n $(git status --porcelain -- . $allowed) ]]; then
  if (( dry )); then print "warning: the working tree has changes; a real release refuses (ALLOW_DIRTY=1 overrides)"
  elif [[ ${ALLOW_DIRTY:-} != 1 ]]; then die "the working tree has uncommitted changes; commit them first (or ALLOW_DIRTY=1)"; fi
fi
if [[ $mode != prepare ]]; then
  # Checked first: the last step pushes this commit to the default branch, which must not have moved on.
  run git fetch --quiet origin "$default_branch"
  git merge-base --is-ancestor "origin/$default_branch" HEAD || must "origin/$default_branch has commits that are not here"
fi

# --- Notes ----------------------------------------------------------------------------------------------------------
notes=$(mktemp -t harbor-notes)
trap 'rm -f "$notes"' EXIT
if [[ -n $notes_file ]]; then
  cp "$notes_file" "$notes"
elif [[ $mode == prepared && -s $kept_notes ]]; then
  cp "$kept_notes" "$notes"
else
  last=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)
  git log --no-merges --format='- %s' ${last:+$last..}HEAD > "$notes"
  [[ -s $notes ]] || print "Small fixes." > "$notes"
fi
print "Notes:"; sed 's/^/  /' "$notes"

# --- Prepare --------------------------------------------------------------------------------------------------------
bump() {
  sed -i '' -e "s/^    MARKETING_VERSION: \".*\"\$/    MARKETING_VERSION: \"$next_marketing\"/" \
            -e "s/^    CURRENT_PROJECT_VERSION: \".*\"\$/    CURRENT_PROJECT_VERSION: \"$next_build\"/" \
            -e "s/^    HARBOR_VERSION: \".*\"\$/    HARBOR_VERSION: \"$next\"/" project.yml
  grep -q "HARBOR_VERSION: \"$next\"" project.yml || die "could not set HARBOR_VERSION in project.yml"
}
# Adds this version to an AltStore / SideStore source.
feed() {
  python3 -I - "$1" "$next" "$next_marketing" "$next_build" "$today" "$notes" "$size" "$repo" "$tag" "$asset" "$dry" <<'PY'
import json, sys
path, full, marketing, build, date, notes, size, repo, tag, asset, dry = sys.argv[1:]
text = open(notes).read().strip()
if "-beta." in full:
    text = f"Beta {full.split('-beta.')[1]} of {marketing}.\n\n{text}"
entry = {"version": marketing, "buildVersion": build, "marketingVersion": full, "date": date,
         "localizedDescription": text, "downloadURL": f"https://github.com/{repo}/releases/download/{tag}/{asset}",
         "size": int(size), "minOSVersion": "26.0"}
if dry == "1":
    print(f"  {path} gets:", json.dumps(entry, ensure_ascii=False))
    sys.exit()
source = json.load(open(path))
versions = source["apps"][0]["versions"]
versions[:] = [v for v in versions if not (v.get("version") == marketing and v.get("buildVersion") == build)]
versions.insert(0, entry)
with open(path, "w") as f:
    json.dump(source, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
}
if [[ $mode != prepared ]]; then
  run bump
  run xcodegen generate --quiet
  run rm -f "dist/$asset" "dist/$old_asset"
  run env HARBOR_VERSION="$next" scripts/make-ipa.sh
  run cp "dist/$asset" "dist/$old_asset"
  run cp "$notes" "$kept_notes"
  size=0
  (( dry )) || size=$(stat -f%z "dist/$asset")
  if (( feeds )); then
    print "+ add $next to altstore-beta.json"; feed altstore-beta.json
    if [[ $channel == public ]]; then print "+ add $next to altstore.json"; feed altstore.json; fi
  fi
fi
if [[ $mode == prepare ]]; then
  (( dry )) && print "Dry run: nothing was changed." || print "Prepared $tag: dist/$asset, dist/$old_asset. Nothing was committed or sent. Next: --prepared"
  exit 0
fi

# --- Check what is about to go out ----------------------------------------------------------------------------------
in_ipa() { unzip -p "$1" Payload/Harbor.app/Info.plist 2>/dev/null | plutil -extract "$2" raw -o - - 2>/dev/null; }
if (( ! dry )) || [[ $mode == prepared ]]; then
  for f in "dist/$asset" "dist/$old_asset"; do
    if [[ ! -s $f ]]; then must "$f is missing: run --prepare"; continue; fi
    [[ $f -nt project.yml ]] || must "$f is older than the version change: run --prepare again"
    [[ $(in_ipa "$f" HarborVersion) == $next && $(in_ipa "$f" CFBundleVersion) == $next_build ]] || must "$f is not $next (build $next_build)"
  done
  cmp -s "dist/$asset" "dist/$old_asset" || must "dist/$asset and dist/$old_asset are not the same file"
  if (( feeds )); then
    for f in ${(M)files:#altstore*}; do
      python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))["apps"][0]["versions"][0]
sys.exit(not (v["marketingVersion"] == sys.argv[2] and v["downloadURL"].endswith(f"/v{sys.argv[2]}/{sys.argv[3]}") and str(v["size"]) == sys.argv[4]))' \
        $f "$next" "$asset" "$(stat -f%z "dist/$asset" 2>/dev/null)" || must "$f does not list this $asset: run --prepare again"
    done
  fi
fi

# --- Publish: commit, tag, release, and the default branch last -------------------------------------------------------
commit() {
  git add -- $files
  git diff --cached --quiet || git commit --quiet -m "Release $tag"
}
run commit
git rev-parse -q --verify "refs/tags/$tag" >/dev/null || run git tag "$tag"
run git push origin "refs/tags/$tag"
if [[ $channel == beta ]]; then flags=(--prerelease --latest=false); else flags=(--latest); fi
run gh release create "$tag" "dist/$asset" "dist/$old_asset" --repo "$repo" --verify-tag --title "Pier $next" --notes-file "$notes" $flags
run git push origin "HEAD:refs/heads/$default_branch"
(( dry )) && print "Dry run: nothing was changed." || print "Released $tag: https://github.com/$repo/releases/tag/$tag"
