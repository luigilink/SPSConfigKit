#!/usr/bin/env bash
# Builds the offline HTML version of the wiki (wiki/*.md) with pandoc.
#
# Usage: .github/scripts/build-offline-docs.sh [output-dir] [version-label]
#   output-dir     where the HTML files are written (default: scripts/docs)
#   version-label  shown in the page footer, e.g. the release tag (default: empty)
#
# Every page is a standalone HTML file with inlined CSS (no CDN, no JavaScript,
# no web font), so the result can be read on a machine without Internet access.
# Home.md becomes index.html and _Sidebar.md becomes the navigation menu of every page.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
wiki_dir="$repo_root/wiki"
assets_dir="$repo_root/.github/offline-docs"
out_dir="${1:-$repo_root/scripts/docs}"
version="${2:-}"

command -v pandoc >/dev/null || { echo "pandoc is required" >&2; exit 1; }

export WIKI_DIR="$wiki_dir"
reader="gfm+gfm_auto_identifiers"

rm -rf "$out_dir"
mkdir -p "$out_dir"

sidebar="$(mktemp)"
trap 'rm -f "$sidebar"' EXIT
pandoc -f "$reader" -t html --lua-filter "$assets_dir/rewrite-links.lua" \
  "$wiki_dir/_Sidebar.md" -o "$sidebar"

for md in "$wiki_dir"/*.md; do
  name="$(basename "$md" .md)"
  # _Sidebar and _Footer are GitHub Wiki layout files, not pages.
  [[ "$name" == _* ]] && continue

  target="$name"
  [[ "$name" == "Home" ]] && target="index"

  title="$(sed -n 's/^# *//p' "$md" | head -n 1)"
  [[ "$name" == "Home" ]] && title="Home"

  pandoc -f "$reader" -t html5 --standalone --embed-resources \
    --template "$assets_dir/template.html" \
    --css "$assets_dir/style.css" \
    --lua-filter "$assets_dir/rewrite-links.lua" \
    --include-before-body "$sidebar" \
    --metadata "pagetitle=${title:-$name}" \
    --variable "version=$version" \
    "$md" -o "$out_dir/$target.html"
done

echo "Offline documentation written to $out_dir"
