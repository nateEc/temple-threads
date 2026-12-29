#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $EUID == 0 || -z $HOME || $HOME == / ]]; then
    echo "Run this from your own macOS account without sudo." >&2
    exit 1
fi

domain="gui/$UID"
app="$HOME/Applications/Temple Threads.app"
support="$HOME/Library/Application Support/Temple Threads"
agents="$HOME/Library/LaunchAgents"
ui="com.local.temple-threads"
# Preserve the original dashboard label so upgrades don't start two servers.
dashboard="com.local.codex-four-thread-dashboard"

if [[ -L "$app" || ( -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$ui" ) ]]; then
    echo "A different app or symlink already exists at $app." >&2
    exit 1
fi

scripts/build.sh
umask 077
mkdir -p "$HOME/Applications" "$support" "$agents"
stage=$(mktemp -d "$HOME/Applications/.temple-install.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "build/Temple Threads.app" "$stage/new.app"
codesign --verify --strict "$stage/new.app"

/usr/bin/python3 -I -B - "$stage" "$app" "$ui" "$dashboard" <<'PY'
from pathlib import Path
import plistlib
import sys

stage, app, ui, dashboard = sys.argv[1:]
contents = Path(app) / "Contents"

def agent(label, arguments, keep_alive):
    job = dict(Label=label, ProgramArguments=arguments, RunAtLoad=True,
               KeepAlive=keep_alive, LimitLoadToSessionType="Aqua")
    (Path(stage) / (label + ".plist")).write_bytes(plistlib.dumps(job))

agent(ui, [str(contents / "MacOS/TempleThreads")], {"SuccessfulExit": False})
agent(dashboard, ["/usr/bin/python3", "-I", "-B", str(contents / "Resources/serve.py")], True)
PY

if [[ ! -e "$support/tracked.json" ]]; then
    (set -C; printf '[]\n' > "$support/tracked.json")
fi

# Keep the old app and both agents until launchd accepts the new pair.
rollback() {
    trap - EXIT
    echo "Installation failed. Restoring the previous installation from $stage." >&2
    for label in "$ui" "$dashboard"; do
        if [[ ! -f "$stage/$label.plist" ]] && launchctl print "$domain/$label" >/dev/null 2>&1; then
            launchctl bootout "$domain/$label"
        fi
    done
    if [[ ! -d "$stage/new.app" ]]; then
        mv "$app" "$stage/new.app"
    fi
    if [[ -d "$stage/previous.app" ]]; then
        mv "$stage/previous.app" "$app"
    fi
    for label in "$dashboard" "$ui"; do
        if [[ -f "$stage/$label.backup" ]]; then
            mv -f "$stage/$label.backup" "$agents/$label.plist"
            if [[ -f "$stage/$label.stopped" ]]; then
                launchctl bootstrap "$domain" "$agents/$label.plist"
            fi
        elif [[ ! -f "$stage/$label.plist" ]]; then
            rm -f "$agents/$label.plist"
        fi
    done
    rm -rf "$stage"
}

trap rollback EXIT
for label in "$ui" "$dashboard"; do
    if [[ -f "$agents/$label.plist" ]]; then
        cp -p "$agents/$label.plist" "$stage/$label.backup"
    fi
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label"
        touch "$stage/$label.stopped"
    fi
done
if [[ -d "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
mv "$stage/new.app" "$app"
for label in "$dashboard" "$ui"; do
    mv -f "$stage/$label.plist" "$agents/$label.plist"
    launchctl bootstrap "$domain" "$agents/$label.plist"
done
trap 'rm -rf "$stage"' EXIT

echo "Installed $app. Open the menu bar icon and choose Add side chats…"
echo "Dashboard URL http://127.0.0.1:8764/"
