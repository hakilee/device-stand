#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

for script in scripts/*.sh; do
    bash -n "$script"
done

options=(--configuration .swift-format --recursive Package.swift Sources Tests scripts)
if [[ $# -eq 1 && $1 == --fix ]]; then
    xcrun swift-format format --in-place "${options[@]}"
elif [[ $# -ne 0 ]]; then
    echo "Usage: scripts/lint.sh [--fix]" >&2
    exit 64
fi
xcrun swift-format lint --strict "${options[@]}"

host="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host"
xcrun swift -I "$host" -L "$host" scripts/DesignLint.swift
