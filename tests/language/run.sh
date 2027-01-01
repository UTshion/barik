#!/bin/bash
# tests/language/run.sh path/to/Barik.app
# Works on a copy of the app; the one given is left alone.
set -euo pipefail
cd "$(dirname "$0")/../.."
copy="$(mktemp -d)"
trap 'rm -rf "$copy"' EXIT
cp -R "$1" "$copy/Barik.app"
test="$copy/Barik.app/Contents/MacOS/language-test"
swiftc -swift-version 6 -default-isolation MainActor \
    Barik/Utils/AppLanguage.swift tests/language/main.swift -o "$test"
"$test" -AppleLanguages '(ja)' | grep -x 'system: Barik を終了'
"$test" -AppleLanguages '(en)' | grep -x 'system: Quit Barik'
"$test" -AppleLanguages '(th)' | grep -x 'system: Quit Barik'
echo "ok"
