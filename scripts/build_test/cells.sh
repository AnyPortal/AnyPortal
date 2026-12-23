#!/bin/bash
# Runs inside the container: unpack the source from stdin, then build each cell.
# usage: cells.sh <linux|android> <cell>...
set -uo pipefail

os="$1"
shift

status=0
report () {
  echo "$2" > "/results/$1"
  [[ $2 == pass ]] || status=1
}

if ! { tar -x -C /src && flutter pub get && bash scripts/prepare.sh "$os"; }; then
  echo "setup failed"
  for cell in "$@"; do report "$cell" "fail (setup)"; done
  exit 1
fi

for cell in "$@"; do
  echo "=== $cell"
  case "$cell" in
    linux) cmd=(flutter build linux --release) ;;
    android-*) cmd=(flutter build apk --release --split-per-abi --flavor "${cell#android-}") ;;
  esac
  if "${cmd[@]}"; then report "$cell" pass; else report "$cell" fail; fi
done
exit "$status"
