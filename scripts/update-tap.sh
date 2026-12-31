#!/bin/bash
# update-tap.sh — Bumps the doccompressor cask in the Homebrew tap to a
# released version: downloads the release zip, computes its sha256, creates
# the cask from the template when missing, and rewrites version + sha256.
# Prints the diff and a suggested commit message; never commits or pushes.
# Run from anywhere: scripts/update-tap.sh [version]  (e.g. 1.0.0 or v1.0.0)
# Without a version, the latest non-prerelease release of the app repo is used.
#
# The tap checkout is expected at Homebrew's default tap path; override with
# TAP_DIR=/path/to/homebrew-tap.

set -euo pipefail

repo="pattespatte/DocCompressor"
tap_dir="${TAP_DIR:-$(brew --repository)/Library/Taps/pattespatte/homebrew-tap}"
cask="$tap_dir/Casks/doccompressor.rb"

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [version]" >&2
  exit 2
fi

if [[ $# -eq 1 ]]; then
  version="${1#v}"
else
  echo "== Finding the latest release of $repo"
  version=$(gh release list -R "$repo" --limit 20 --json tagName,isPrerelease \
    --jq 'map(select(.isPrerelease | not))[0].tagName' | sed 's/^v//')
  if [[ -z "$version" || "$version" == "null" ]]; then
    echo "No releases found for $repo" >&2
    exit 1
  fi
fi
tag="v$version"

echo "== Updating the cask to $version"
if [[ ! -f "$cask" ]]; then
  echo "== No cask at $cask — creating it from the template"
  mkdir -p "$(dirname "$cask")"
  cat > "$cask" <<'EOF'
cask "doccompressor" do
  version "0.0.0"
  sha256 "NO_SHA256_SET"

  url "https://github.com/pattespatte/DocCompressor/releases/download/v#{version}/DocCompressor-#{version}-macos.zip"
  name "DocCompressor"
  desc "Shrink DOCX, PPTX and XLSX files by compressing their embedded images"
  homepage "https://github.com/pattespatte/DocCompressor"

  # Stanza order matters to `brew style`: depends_on formula: before macos:.
  depends_on formula: "pngquant"
  depends_on macos: :ventura

  app "DocCompressor.app"
  binary "#{appdir}/DocCompressor.app/Contents/MacOS/DocCompressor", target: "doccompressor"
end
EOF
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/doccompressor-update-tap.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

echo "== Downloading the $tag asset"
gh release download "$tag" -R "$repo" --pattern "DocCompressor-$version-macos.zip" --dir "$tmp"
zip="$tmp/DocCompressor-$version-macos.zip"

echo "== Checking the zip"
# The listing is captured first: piping unzip straight into `grep -q` makes
# unzip die of SIGPIPE once grep exits on its first match, and `set -o
# pipefail` would then treat the pipeline as failed even on a match.
zip_listing=$(unzip -l "$zip")
grep -q "DocCompressor.app/Contents/Info.plist" <<<"$zip_listing" \
  || { echo "Zip does not contain DocCompressor.app at its root" >&2; exit 1; }
unzip -p "$zip" "DocCompressor.app/Contents/Info.plist" > "$tmp/Info.plist"
zip_version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$tmp/Info.plist")
[[ "$zip_version" == "$version" ]] \
  || { echo "Zip reports version $zip_version, expected $version" >&2; exit 1; }

sha256=$(shasum -a 256 "$zip" | awk '{print $1}')
echo "sha256 $sha256"

echo "== Rewriting $cask"
cp "$cask" "$tmp/doccompressor.rb.before"
# Replace only the quoted values so the trailing newline on each line survives.
CASK_VERSION="$version" CASK_SHA256="$sha256" perl -pi -e '
  s/^(\s*version )"[^"]*"/$1"$ENV{CASK_VERSION}"/;
  s/^(\s*sha256 )"[^"]*"/$1"$ENV{CASK_SHA256}"/;
' "$cask"

if cmp -s "$tmp/doccompressor.rb.before" "$cask"; then
  echo "== No changes: the cask already points at $version"
else
  echo "== Diff"
  diff -u "$tmp/doccompressor.rb.before" "$cask" || true
  echo
  echo "Suggested commit message:"
  echo "  Bump doccompressor to $version"
fi
