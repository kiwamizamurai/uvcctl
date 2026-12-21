#!/bin/sh
set -eu
if [ "$#" -lt 4 ]; then
  echo "usage: render-formula.sh <owner> <repo> <version> <sha256> [download-base-url]" >&2
  exit 2
fi
owner="$1"
repo="$2"
version="${3#v}"
sha256="$4"
base="${5:-https://github.com/${owner}/${repo}/releases/download/v${version}}"
case "$sha256" in
  *[!0-9a-f]*|"") echo "sha256 must be lowercase hex" >&2; exit 2 ;;
esac
if [ "${#sha256}" -ne 64 ]; then
  echo "sha256 must be 64 characters" >&2
  exit 2
fi
cat <<RUBY
class Uvcctl < Formula
  desc "Control UVC cameras on macOS, with live detection and an MCP server"
  homepage "https://github.com/${owner}/${repo}"
  url "${base}/uvcctl-${version}-macos-universal.tar.gz"
  sha256 "${sha256}"
  license "MIT"

  depends_on macos: :sonoma

  def install
    bin.install "uvcctl"
    generate_completions_from_executable(bin/"uvcctl", "--generate-completion-script")
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/uvcctl --version")
    assert_match "names", shell_output("#{bin}/uvcctl --help")
  end
end
RUBY
