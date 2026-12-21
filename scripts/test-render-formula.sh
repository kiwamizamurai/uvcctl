#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
sha=$(printf 'x' | shasum -a 256 | cut -d' ' -f1)
out=$("$here/render-formula.sh" acme uvcctl v1.2.3 "$sha")

check() {
  printf '%s\n' "$out" | grep -qF "$1" || { echo "FAIL: missing: $1"; exit 1; }
}
check 'class Uvcctl < Formula'
check 'homepage "https://github.com/acme/uvcctl"'
check 'url "https://github.com/acme/uvcctl/releases/download/v1.2.3/uvcctl-1.2.3-macos-universal.tar.gz"'
check "sha256 \"$sha\""
check 'bin.install "uvcctl"'
check 'generate_completions_from_executable(bin/"uvcctl", "--generate-completion-script")'

if printf '%s\n' "$out" | grep -qE '^  version "'; then echo "FAIL: redundant version line"; exit 1; fi

custom=$("$here/render-formula.sh" acme uvcctl 1.2.3 "$sha" file:///tmp/dist)
printf '%s\n' "$custom" | grep -qF 'url "file:///tmp/dist/uvcctl-1.2.3-macos-universal.tar.gz"' || { echo "FAIL: custom base url"; exit 1; }

if "$here/render-formula.sh" acme uvcctl 1.2.3 "ZZZ" >/dev/null 2>&1; then echo "FAIL: accepted a bad sha256"; exit 1; fi
if "$here/render-formula.sh" acme uvcctl 1.2.3 >/dev/null 2>&1; then echo "FAIL: accepted missing arguments"; exit 1; fi
if command -v ruby >/dev/null 2>&1; then printf '%s\n' "$out" | ruby -c >/dev/null || { echo "FAIL: not valid Ruby"; exit 1; }; fi
echo "render-formula: ok"
