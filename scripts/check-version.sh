#!/bin/sh
set -eu
tag="${1:?usage: check-version.sh <tag>}"
declared=$(sed -nE 's/^let uvcctlVersion = "([^"]+)"$/\1/p' Sources/uvcctl/MCP.swift)
if [ "v$declared" != "$tag" ]; then
  echo "Tag $tag does not match uvcctlVersion v$declared in Sources/uvcctl/MCP.swift"
  exit 1
fi
