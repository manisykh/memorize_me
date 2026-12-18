#!/bin/sh
set -eu

ios_dir="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
plist="$ios_dir/Runner/GoogleService-Info.plist"
if [ ! -f "$plist" ]; then
  echo 'Place the Firebase iOS GoogleService-Info.plist in ios/Runner first.' >&2
  exit 1
fi

/usr/bin/plutil -lint "$plist"
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print BUNDLE_ID' "$plist")
client_id=$(/usr/libexec/PlistBuddy -c 'Print CLIENT_ID' "$plist")
reversed_id=$(/usr/libexec/PlistBuddy -c 'Print REVERSED_CLIENT_ID' "$plist")
if [ "$bundle_id" != 'com.memorize.me' ] || ! printf '%s\n' "$client_id" "$reversed_id" | awk '
  NR == 1 && /^[A-Za-z0-9-]+\.apps\.googleusercontent\.com$/ { split($0, parts, "."); expected="com.googleusercontent.apps." parts[1] }
  NR == 2 && expected != "" && $0 == expected { ok=1 }
  END { exit !ok }
'; then
  echo 'Firebase plist must match com.memorize.me and contain its iOS Google OAuth client.' >&2
  exit 1
fi

# Firebase에서 받은 OAuth 설정을 빌드에 주입해 저장소에 값이 섞이지 않게 합니다.
printf 'GOOGLE_IOS_CLIENT_ID = %s\nGOOGLE_IOS_REVERSED_CLIENT_ID = %s\n' \
  "$client_id" "$reversed_id" > "$ios_dir/Flutter/GoogleSignIn.xcconfig"
