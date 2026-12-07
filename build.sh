#!/bin/bash
# Build "Link Router.app" into ./build. With --install, copy it to ~/Applications,
# register it with Launch Services and (re)start it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Link Router.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/LinkRouter "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
# Ad-hoc on purpose: macOS rejects its "access data from other apps" grant for apps signed with a self-signed
# certificate (the toggle flips back off). An ad-hoc grant is lost on rebuild, but Link Router caches the Chrome
# profiles it read, so it keeps routing; macOS only asks again if the cache needs refreshing.
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/Link Router.app"
  pkill -x LinkRouter || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
  open "$DEST"
  echo "Installed and started $DEST"
fi
