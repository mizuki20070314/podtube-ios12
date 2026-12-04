#!/bin/bash
# Installs the simulator build and takes screenshots of several screens (used by CI; run on macOS).
# usage: Tools/ci_screenshots.sh <PodTube.app> <simulator-udid> [scenario-filter] [full|core]
#   full = every screen (reference phone), core = the key screens (notch phone, iPad)
set -u
APP="$1"
UDID="$2"
FILTER="${3:-}"
SET="${4:-full}"
BUNDLE=com.podtube.ios12
OUT=shots
mkdir -p "$OUT"

xcrun simctl install "$UDID" "$APP"

# is a shot selected by the filter (comma-separated substrings of the names)?
want() {
  [ -z "$FILTER" ] && return 0
  local f
  for f in ${FILTER//,/ }; do [[ "$1" == *"$f"* ]] && return 0; done
  return 1
}

# name, seconds to wait, launch args...
shot() {
  local name="$1"; local wait="$2"; shift 2
  want "$name" || return
  echo "=== $name"
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" -AppleLanguages "(ja)" -AppleLocale ja_JP "$@" || echo "launch failed"
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png" || echo "screenshot failed"
  # keep a crash marker if the app is no longer running
  if ! xcrun simctl spawn "$UDID" launchctl list 2>/dev/null | grep -q "UIKitApplication:$BUNDLE"; then
    echo "!!! app not running after $name" | tee -a "$OUT/crashes.txt"
  fi
}

VID=dQw4w9WgXcQ

# Picture in Picture has to outlive the app leaving the foreground (Settings is opened on top of it here). Only on the iPad:
# the iPhone simulators say the OS has no PiP. Two frames a few seconds apart, so that a picture that moves on can be told
# from one that froze.
pip_background() {
  local name=59_pip_background
  want "$name" || return
  xcrun simctl list devices | grep "$UDID" | grep -q iPad || return
  echo "=== $name"
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" -AppleLanguages "(ja)" -AppleLocale ja_JP -pt-theme dark -route "watch:$VID;wait:9;w:controls;w:pip;wait:3" || echo "launch failed"
  sleep 18
  xcrun simctl launch "$UDID" com.apple.Preferences || echo "launch of Settings failed"
  sleep 4
  xcrun simctl io "$UDID" screenshot "$OUT/${name}_a.png" || echo "screenshot failed"
  sleep 4
  xcrun simctl io "$UDID" screenshot "$OUT/${name}_b.png" || echo "screenshot failed"
}

if [ "$SET" = "full" ]; then
shot 01_home_dark 16 -pt-theme dark
shot 02_home_light 16 -pt-theme light
shot 03_search 14 -pt-theme dark -route "search:猫"
shot 04_suggest 6 -pt-theme dark -route "suggest:ねこ"
shot 05_watch 18 -pt-theme dark -route "watch:$VID"
shot 06_watch_mini 18 -pt-theme dark -route "watch:$VID;wait:9;minimize;wait:2"
shot 07_comments 22 -pt-theme dark -route "watch:$VID;wait:9;comments"
shot 07b_replies 24 -pt-theme dark -route "watch:$VID;wait:9;replies"
shot 07c_livechat 30 -pt-theme dark -route "watchlive:ニュース;wait:6;livechat"
shot 08_channel 14 -pt-theme dark -route "channel:UCuAXFkgsw1L7xaCfnd5JJOw"
shot 09_playlist 14 -pt-theme dark -route "playlist:PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI"
shot 10_shorts 22 -pt-theme dark -route "tab:1"
shot 10b_shorts_from_home 22 -pt-theme dark -route "shorts:$VID"
shot 11_subs 6 -pt-theme dark -route "tab:2"
shot 12_library 6 -pt-theme dark -route "tab:3"
shot 13_settings 6 -pt-theme dark -route "settings"
shot 14_sheet 6 -pt-theme dark -route "sheet"
shot 15_landscape 22 -pt-theme dark -route "watch:$VID;wait:9;landscape;wait:3"
shot 16_watch_light 18 -pt-theme light -route "watch:$VID"
shot 17_controls 14 -pt-theme dark -route "watch:$VID;wait:7;w:seek60;wait:2;w:controls"
shot 18_captions 22 -pt-theme dark -route "watch:$VID;wait:8;w:captions;wait:3;w:seek60;wait:4"
shot 19_description 16 -pt-theme dark -route "watch:$VID;wait:7;w:expand"
shot 20_player_settings 14 -pt-theme dark -route "watch:$VID;wait:7;w:settings"
shot 21_search_light 14 -pt-theme light -route "search:ホロライブ"
shot 22_shorts_light 22 -pt-theme light -route "tab:1"
shot 24_diag 26 -pt-theme dark -route "diag"
shot 25_channel_about 20 -pt-theme dark -route "channel:UCuAXFkgsw1L7xaCfnd5JJOw;wait:7;channeltab:概要"
shot 26_channel_live 16 -pt-theme dark -route "channel:UCGCZAYq5Xxojl_tSXcVJhiQ;wait:7;channeltab:live"
shot 30_home_320 16 -pt-theme dark -pt-size 320x568
shot 31_watch_320 18 -pt-theme dark -pt-size 320x568 -route "watch:dQw4w9WgXcQ;wait:7;w:controls"
shot 32_library_320 8 -pt-theme dark -pt-size 320x568 -route "tab:3"
shot 33_downloads 6 -pt-theme dark -route "tab:3;downloads"
shot 34_manage_subs 6 -pt-theme dark -route "tab:2;manage"
shot 23_chapters 18 -pt-theme dark -route "watch:aircAruvnKk;wait:8;w:chapters"

# The stats overlay. (The audio track list cannot be shot here: the runner's address gets a bot check for every video
# with several audio tracks that was tried.)
shot 35_stats 16 -pt-theme dark -route "watch:$VID;wait:9;w:stats"
shot 36_stats_320 18 -pt-theme dark -pt-size 320x568 -route "watch:$VID;wait:9;w:stats;w:controls"
shot 37_stats_landscape 22 -pt-theme dark -route "watch:$VID;wait:9;w:stats;landscape;wait:3"

# Picture in Picture: the button (only where the OS offers PiP; the simulators are iOS 18, so it shows), then the PiP window itself.
shot 38_pip_button 14 -pt-theme dark -route "watch:$VID;wait:7;w:controls"
shot 39_pip_button_320 16 -pt-theme dark -pt-size 320x568 -route "watch:$VID;wait:7;w:controls"
shot 58_pip_active 22 -pt-theme dark -route "watch:$VID;wait:9;w:controls;w:pip;wait:4"

# Google sign-in. The signed-in screens run on canned data (-pt-demo-account), never on a real account.
shot 40_signin 6 -pt-theme dark -route "signin"
shot 41_signin_light 6 -pt-theme light -route "signin"
shot 42_home_account 20 -pt-theme dark -pt-demo-account
shot 43_subs_account 18 -pt-theme dark -pt-demo-account -route "tab:2"
shot 44_library_account 10 -pt-theme dark -pt-demo-account -route "tab:3"
shot 46_settings_account 6 -pt-theme dark -pt-demo-account -route "settings"
shot 47_watchlater_account 10 -pt-theme dark -pt-demo-account -route "tab:3;acctlist:watchLater"
shot 48_playlists_account 10 -pt-theme dark -pt-demo-account -route "tab:3;acctlist:playlists"
shot 49_account_playlist 10 -pt-theme dark -pt-demo-account -route "accountplaylist:PLdemo1"
shot 50_save_sheet 8 -pt-theme dark -pt-demo-account -route "savesheet"
shot 51_library_account_320 10 -pt-theme dark -pt-demo-account -pt-size 320x568 -route "tab:3"
shot 52_signin_320 6 -pt-theme dark -pt-size 320x568 -route "signin"
shot 53_home_account_light 20 -pt-theme light -pt-demo-account
shot 54_home_account_320 20 -pt-theme dark -pt-demo-account -pt-size 320x568
shot 55_history_account 16 -pt-theme dark -pt-demo-account -route "tab:3;acctlist:history"
shot 56_history_320 16 -pt-theme dark -pt-demo-account -pt-size 320x568 -route "tab:3;acctlist:history"
shot 57_history_local 12 -pt-theme dark -route "tab:3;localhistory"

# The seek bar held by a finger (no touches in a script: w:scrub / w:fine put the player in that state, on a made-up
# storyboard where the video has none): the pill over the bar, then the film strip once the finger slides up.
shot 95_scrub 14 -pt-theme dark -route "watch:$VID;wait:7;w:scrub:0.4"
shot 96_fine 14 -pt-theme dark -route "watch:$VID;wait:7;w:fine:0.4"
shot 97_fine_320 16 -pt-theme dark -pt-size 320x568 -route "watch:$VID;wait:7;w:fine:0.4"
fi

if [ "$SET" = "core" ]; then
shot 70_home 16 -pt-theme dark
shot 71_watch 18 -pt-theme dark -route "watch:$VID"
shot 72_watch_controls 14 -pt-theme dark -route "watch:$VID;wait:7;w:controls"
shot 73_comments 22 -pt-theme dark -route "watch:$VID;wait:9;comments"
shot 73b_replies 24 -pt-theme dark -route "watch:$VID;wait:9;replies"
shot 73c_livechat 30 -pt-theme dark -route "watchlive:ニュース;wait:6;livechat"
shot 74_landscape 22 -pt-theme dark -route "watch:$VID;wait:9;landscape;wait:3"
shot 75_mini 18 -pt-theme dark -route "watch:$VID;wait:9;minimize;wait:2"
shot 91_pip_active 22 -pt-theme dark -route "watch:$VID;wait:9;w:controls;w:pip;wait:4"
shot 92_pip_button 14 -pt-theme dark -route "watch:$VID;wait:7;w:controls"
pip_background
shot 76_search 14 -pt-theme dark -route "search:猫"
shot 77_channel 14 -pt-theme dark -route "channel:UCuAXFkgsw1L7xaCfnd5JJOw"
shot 77b_channel_live 16 -pt-theme dark -route "channel:UCGCZAYq5Xxojl_tSXcVJhiQ;wait:7;channeltab:live"
shot 78_shorts 22 -pt-theme dark -route "tab:1"
shot 79_subs 6 -pt-theme dark -route "tab:2"
shot 80_library 6 -pt-theme dark -route "tab:3"
shot 81_settings 6 -pt-theme dark -route "settings"
shot 82_sheet 6 -pt-theme dark -route "sheet"
shot 83_signin 6 -pt-theme dark -route "signin"
shot 84_home_account 20 -pt-theme dark -pt-demo-account
shot 86_subs_account 18 -pt-theme dark -pt-demo-account -route "tab:2"
shot 85_library_account 10 -pt-theme dark -pt-demo-account -route "tab:3"
shot 87_history_account 16 -pt-theme dark -pt-demo-account -route "tab:3;acctlist:history"
shot 88_history_merged 16 -pt-theme dark -pt-demo-account -route "seedhistory;tab:3;acctlist:history"
shot 98_library_merged 12 -pt-theme dark -pt-demo-account -route "seedhistory;tab:3"
shot 89_home_scrolled 20 -pt-theme dark -route "wait:10;scroll:1400;wait:1"
shot 90_home_retap 20 -pt-theme dark -route "wait:10;scroll:1400;wait:1;retap;wait:2"
shot 93_scrub 14 -pt-theme dark -route "watch:$VID;wait:7;w:scrub:0.4"
shot 94_fine 14 -pt-theme dark -route "watch:$VID;wait:7;w:fine:0.4"
shot 95_fine_landscape 22 -pt-theme dark -route "watch:$VID;wait:9;landscape;wait:3;w:fine:0.6"

# iPad held sideways: the home screen becomes three columns of cards and the watch page two panes. "orient:landscape" turns
# the screen the way the iPad's own rotation does (not the fullscreen of "landscape"); the simulator then stays turned, so
# the group ends with a launch that turns it back.
ROTATED=0
ipad_shot() {
  xcrun simctl list devices | grep "$UDID" | grep -q iPad || return
  want "$1" && ROTATED=1
  shot "$@"
}
ipad_shot 100_ipad_home_landscape 20 -pt-theme dark -route "orient:landscape;wait:2"
ipad_shot 101_ipad_watch_landscape 24 -pt-theme dark -route "orient:landscape;wait:2;watch:$VID;wait:9"
ipad_shot 102_ipad_watch_landscape_light 24 -pt-theme light -route "orient:landscape;wait:2;watch:$VID;wait:9"
ipad_shot 103_ipad_comments_landscape 26 -pt-theme dark -route "orient:landscape;wait:2;watch:$VID;wait:9;comments"
ipad_shot 103b_ipad_replies_landscape 26 -pt-theme dark -route "orient:landscape;wait:2;watch:$VID;wait:9;replies"
ipad_shot 103c_ipad_livechat_landscape 30 -pt-theme dark -route "orient:landscape;wait:2;watchlive:ニュース;wait:6;livechat"
ipad_shot 104_ipad_mini_landscape 24 -pt-theme dark -route "orient:landscape;wait:2;watch:$VID;wait:9;minimize;wait:2"
ipad_shot 105_ipad_expand_landscape 24 -pt-theme dark -route "orient:landscape;wait:2;watch:$VID;wait:7;w:expand"
ipad_shot 106_ipad_controls_landscape 24 -pt-theme dark -route "orient:landscape;wait:2;watch:$VID;wait:7;w:controls"
ipad_shot 107_ipad_channel_live_landscape 20 -pt-theme dark -route "orient:landscape;wait:2;channel:UCGCZAYq5Xxojl_tSXcVJhiQ;wait:7;channeltab:live;wait:2"
if [ "$ROTATED" = 1 ]; then
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" -AppleLanguages "(ja)" -AppleLocale ja_JP -route "orient:portrait;wait:2" || echo "launch failed"
  sleep 6
fi
fi

# Live streams (24/7 news channels): the player must start, or show the AVFoundation error.
shot 60_live_cbs 26 -pt-theme dark -route "watch:1w9CMPt0Sic"
shot 61_live_cbs_controls 22 -pt-theme dark -route "watch:1w9CMPt0Sic;wait:14;w:controls"
shot 62_live_ann 26 -pt-theme dark -route "watch:coYw-eVU0Ks"

xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
ls -la "$OUT"
