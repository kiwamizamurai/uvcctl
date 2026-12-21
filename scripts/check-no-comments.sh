#!/bin/sh
set -eu
hits=$(grep -rnE '(^|[[:space:]])//|/\*' Sources Tests --include='*.swift' | grep -vE '"[^"]*(//|/\*)[^"]*"' || true)
if [ -n "$hits" ]; then
  echo "Comments are not allowed in Swift sources:"
  echo "$hits"
  exit 1
fi
