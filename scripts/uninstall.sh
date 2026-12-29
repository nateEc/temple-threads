#!/bin/bash
set -euo pipefail

if [[ $EUID == 0 || -z $HOME || $HOME == / ]]; then
    echo "Run this from your own macOS account without sudo." >&2
    exit 1
fi

app="$HOME/Applications/Temple Threads.app"
ui="com.local.temple-threads"
for label in "$ui" com.local.codex-four-thread-dashboard; do
    if launchctl print "gui/$UID/$label" >/dev/null 2>&1; then
        launchctl bootout "gui/$UID/$label"
    fi
    rm -f "$HOME/Library/LaunchAgents/$label.plist"
done

if [[ -L "$app" || ( -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$ui" ) ]]; then
    echo "Left an unrelated app or symlink in place at $app." >&2
else
    rm -rf "$app"
fi

echo "Removed login agents. Your watch list remains in ~/Library/Application Support/Temple Threads."
