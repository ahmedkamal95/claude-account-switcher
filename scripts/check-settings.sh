#!/bin/bash
# Checks Settings, Open at login and updating with throwaway copies of the app and a feed on this Mac. Nothing is published.
# It adds one login item file for the test copy, and removes it again.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
work=$(cd "$(mktemp -d)" && pwd -P)
# macOS remembers every identifier it has seen, so each run needs a new one.
id=io.github.claude-switcher.n$RANDOM$RANDOM.settingscheck
agent="$HOME/Library/LaunchAgents/$id.login.plist"
server=""
finish() {
  launchctl bootout "gui/$(id -u)/$id.login" 2>/dev/null || true
  [ -x "$work/first/Switcher Check.app/Contents/MacOS/ClaudeSwitcher" ] && "$work/first/Switcher Check.app/Contents/MacOS/ClaudeSwitcher" --login off >/dev/null || true
  [ -z "$server" ] || kill "$server" 2>/dev/null || true
  rm -f "$agent"
  rm -rf "$work"
}
trap finish EXIT

make_app() { # folder version [identifier]
  local app="$1/Switcher Check.app"
  mkdir -p "$app/Contents/MacOS"
  cp .build/debug/ClaudeSwitcher "$app/Contents/MacOS/"
  cp Resources/Info.plist "$app/Contents/"
  plutil -replace CFBundleIdentifier -string "${3:-$id}" "$app/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string "$2" "$app/Contents/Info.plist"
  plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$app/Contents/Info.plist"
  codesign --force --options runtime --entitlements Resources/App.entitlements --sign - "$app" 2>/dev/null
}
make_app "$work/first" 0.0.0
make_app "$work/installed" 0.0.1
make_app "$work/good" 9.9.9
make_app "$work/other" 9.9.8
make_app "$work/tampered" 9.9.9
echo "# changed" >> "$work/tampered/Switcher Check.app/Contents/MacOS/ClaudeSwitcher"
mkdir -p "$work/feed" "$work/home"
for name in good other tampered; do
  ditto -c -k --keepParent "$work/$name/Switcher Check.app" "$work/feed/$name.zip" &
done
wait
python3 -I - "$work/feed" <<'PY'
import hashlib, http.server, json, os, sys
folder = sys.argv[1]
open(os.path.join(folder, "port"), "w").close()
class Quiet(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a): super().__init__(*a, directory=folder)
    def log_message(self, *a): pass
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Quiet)
base = f"http://localhost:{server.server_port}/"
def feed(name, file, tag="v9.9.9", digest=None):
    data = open(os.path.join(folder, file), "rb").read()
    json.dump({"tag_name": tag, "body": "", "html_url": base, "draft": False, "prerelease": False, "assets": [{
        "name": file, "size": len(data), "digest": "sha256:" + (digest or hashlib.sha256(data).hexdigest()), "browser_download_url": base + file}]},
        open(os.path.join(folder, name + ".json"), "w"))
feed("good", "good.zip"); feed("same", "good.zip", "v0.0.1"); feed("checksum", "good.zip", digest="0" * 64)
feed("tampered", "tampered.zip"); feed("other", "other.zip")
if os.fork(): os._exit(0)
os.setsid()
devnull = os.open(os.devnull, os.O_RDWR)
for fd in (0, 1, 2): os.dup2(devnull, fd)
with open(os.path.join(folder, "port"), "w") as f: f.write(f"{os.getpid()} {base}\n")
server.serve_forever()
PY
until [ -s "$work/feed/port" ]; do sleep 0.1; done
read -r server base < "$work/feed/port"
mkdir -p "$work/sounds"
afconvert -f m4af -d aac /System/Library/Sounds/Glass.aiff "$work/sounds/My sound.m4a"
python3 -I -c 'import sys, wave; w = wave.open(sys.argv[1], "wb"); w.setparams((1, 2, 8000, 0, "NONE", "")); w.writeframes(bytes(2 * 8000 * 31))' "$work/sounds/long.wav"
echo "not a sound" > "$work/sounds/text.mp3"
export CHECK_SOUNDS="$work/sounds" CHECK_FEEDS="$base" CHECK_RELAUNCH="$work/version"

first="$work/first/Switcher Check.app/Contents/MacOS/ClaudeSwitcher"
installed="$work/installed/Switcher Check.app"
result=0
# The case from a real Mac: a copy asked to open at login, was built again, and another copy is the one in use.
echo "first copy at login: $("$first" --login on)"
rm -rf "$work/first"
make_app "$work/first" 0.0.2
run() { # name, then the environment
  rm -f "$work/version"
  env "${@:2}" "$installed/Contents/MacOS/ClaudeSwitcher" --check-settings "$work/home" 2>&1 | tee "$work/log" | grep -E '^(ok|FAIL|note)' || true
  for _ in $(seq 50); do [ -s "$work/version" ] && break; sleep 0.2; done
  if [ "$(cat "$work/version" 2>/dev/null)" = 9.9.9 ] && grep -q '^PASSED SO FAR' "$work/log"; then echo "ok    $1"; else echo "FAIL  $1"; tail -3 "$work/log"; result=1; fi
}
run "pressing Update installs the new version and starts it"
rm -rf "$work/installed" "$work/home"/.claude-switcher
make_app "$work/installed" 0.0.1
run "an automatic update installs the new version and starts it" CHECK_AUTOMATIC=1

# The login item file has to work for macOS itself, so let it start a stand-in.
"$installed/Contents/MacOS/ClaudeSwitcher" --login on >/dev/null
plutil -lint -s "$agent"
printf '#!/bin/sh\necho started > "%s"\n' "$work/started" > "$installed/Contents/MacOS/ClaudeSwitcher"
codesign --force --sign - "$installed" 2>/dev/null
launchctl bootstrap "gui/$(id -u)" "$agent"
for _ in $(seq 50); do [ -s "$work/started" ] && break; sleep 0.2; done
if [ -s "$work/started" ]; then echo "ok    macOS starts the app from the login item file"; else echo "FAIL  macOS starts the app from the login item file"; result=1; fi
[ $result = 0 ] && echo "ALL PASSED"
exit $result
