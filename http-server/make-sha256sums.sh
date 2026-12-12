#!/usr/bin/env bash
# Builds SHA256SUMS.txt for every .msu in the patch folder. Run it after every change.
#   ./make-sha256sums.sh /var/www/html/windows-patches
set -euo pipefail
DIR="${1:-/var/www/html/windows-patches}"
cd "$DIR"
shopt -s nullglob nocaseglob
files=(*.msu)
if [ ${#files[@]} -eq 0 ]; then echo "No .msu files in $DIR"; exit 1; fi
sha256sum "${files[@]}" > SHA256SUMS.txt.new
mv SHA256SUMS.txt.new SHA256SUMS.txt          # replace in one step, so AAP never reads half a file
restorecon SHA256SUMS.txt 2>/dev/null || true
chmod 644 ./*.msu SHA256SUMS.txt
echo "SHA256SUMS.txt updated with ${#files[@]} file(s):"
cat SHA256SUMS.txt
