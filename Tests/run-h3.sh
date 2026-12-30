#!/bin/bash
# Compile and run the H3 hostile media-name regression check.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${TMPDIR:-/tmp}/wipeout-h3-check"
swiftc -parse-as-library \
  -target arm64-apple-macos13.0 \
  -framework DiskArbitration \
  -framework IOKit \
  -o "$out" \
  Sources/WipeoutCore/Disk.swift Sources/WipeoutCore/FormatRunner.swift Tests/HostileMediaNameCheck.swift
"$out"
