#!/bin/sh
# Usage, inside the 5head image: suite/lib/arnie/format.sh <id>...  Arnie formats a file only where its imports resolve.
cd /repo/suite || exit 1
for id in "$@"; do
  tmp=$(mktemp -d)
  cp -r lib/arnie/. "$id/arnie/." "$tmp"
  (cd "$tmp" && find . -name '*.arn' | while read -r file; do arnie fmt "$file" || exit 1; done) || exit 1
  for from in lib/arnie "$id/arnie"; do
    (cd $from && find . -name '*.arn') | while read -r file; do cmp -s "$tmp/$file" "$from/$file" || cp "$tmp/$file" "$from/$file"; done
  done
done
