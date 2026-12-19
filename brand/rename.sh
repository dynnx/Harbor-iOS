#!/bin/zsh
# Swaps the app's name in every place people see it.
#   brand/rename.sh <old> <new>     for example: brand/rename.sh OldName NewName
# Only the whole word <old>, spelled exactly like that, is changed. Bundle IDs, harbor://, saved data, repo addresses
# and the original project's name (Harbor) never contain it, so they stay as they are.
# It stops before touching anything if <new> is already used somewhere: such a swap could not be undone.
set -euo pipefail
[[ $# == 2 ]] || { print -u2 "Usage: $0 <old> <new>"; exit 2 }
cd ${0:A:h:h}
git ls-files -z --cached --others --exclude-standard | python3 -c '
import os, re, sys
old, new = sys.argv[1:]
for name in (old, new):
    if not re.fullmatch(r"[^\W\d_](?:[\w -]*\w)?", name): sys.exit(f"{name!r}: use letters, digits, spaces and - only, starting with a letter")
if old == new: sys.exit("Both names are the same")
if re.fullmatch(r"harbor.*", old, re.I): sys.exit("Harbor is also the original project and part of the code, so it cannot be swapped away")
# A word of its own. "\\n" in front of it is a line break written in JSON, not a letter n.
word = lambda name: re.compile(r"(?:(?<![\w])|(?<=\\n))" + re.escape(name) + r"(?![\w])")
changes, taken = [], []
for path in sys.stdin.read().split("\0"):
    if not path or path in ("brand/rename.sh", "Harbor/Resources/Awards/awards.json") or os.path.islink(path) or not os.path.isfile(path): continue
    try: text = open(path, encoding="utf-8", newline="").read()
    except UnicodeDecodeError: continue
    if word(new).search(text): taken.append(path)
    swapped, count = word(old).subn(lambda _: new, text)
    if count: changes.append((path, swapped, count))
if not changes: sys.exit(f"{old} is nowhere to be found; nothing changed")
if taken: sys.exit(f"{new} is already used here, so the swap could not be undone; nothing changed:\n  " + "\n  ".join(taken[:20]))
for path, swapped, _ in changes:
    with open(path, "w", encoding="utf-8", newline="") as file: file.write(swapped)
print(f"{old} -> {new}: {sum(c[2] for c in changes)} places in {len(changes)} files. Build again to see it.")
articles = [p for p, t, _ in changes if re.search(r"\b[Aa]n? " + re.escape(new) + r"(?!\w)", t)]
if articles: print("Check a/an in front of the name in:\n  " + "\n  ".join(articles))
' "$1" "$2"
