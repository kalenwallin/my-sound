#!/bin/sh
set -e
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
# Everything but the app itself, which has its own entry point.
swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.4" \
  $(ls Sources/*.swift | grep -v MySound.swift) test/test.swift -o "$work/test"
"$work/test"
