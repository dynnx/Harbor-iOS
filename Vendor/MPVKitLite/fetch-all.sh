#!/bin/zsh
cd "$(dirname "$0")"
mkdir -p zips Frameworks
tr "\t" "\n" < artifacts.tsv | xargs -n 3 -P 10 ./fetch.sh
