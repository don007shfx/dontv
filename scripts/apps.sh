#!/usr/bin/env bash
# Installs the apps the profile asks for: STORE_APPS from the Amazon Appstore, Audify from
# its GitHub release, and the latest TiviMate from its maker's site. An app that is already
# there is left as it is, except that TiviMate is updated.
# Usage: ./scripts/apps.sh [--status] [--dry-run] [-y]
#   --status  only list what is installed, what is missing, and what is not in the profile
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
STATUS=0; args=()
for a in "$@"; do case $a in --status) STATUS=1 ;; *) args+=("$a") ;; esac; done
parse_flags ${args[@]+"${args[@]}"}
need_device
load_conf

AUDIFY_PKG=com.music.audify.tv
AUDIFY_URL=https://github.com/sachit1751-art/Audify/releases/download/v1.9.8/tv-prod-armeabi-v7a-release.apk
# The 32-bit TV build: Fire OS on the sticks is 32-bit, and 64-bit Fire TVs run it too.
# Pinned: this hash identifies the exact build. Update it together with the URL.
AUDIFY_SHA256=0edf3a4a5e4a73c82568c1f02e62da1089114a80b0c704aaeeeb88b11e2f8965

# The maker's own download, always the latest version. It is signed with the same key as a
# TiviMate installed from elsewhere, and Android refuses an update signed with another one.
TM_PKG=ar.tvplayer.tv
TM_URL=https://files.tivimate.com/tivimate.apk

# Copied over first, then installed on the TV: `adb install` sends the file while the TV is
# installing it, and with a large app on a busy TV that hung for minutes.
install_apk() {
  local out tmp=/data/local/tmp/dontv-app.apk
  if ! out=$("$ADB" -s "$SERIAL" push "$1" $tmp 2>&1 </dev/null); then
    adb_reconnect
    out=$("$ADB" -s "$SERIAL" push "$1" $tmp 2>&1 </dev/null) || { tail -1 <<<"$out"; return 1; }
  fi
  out=$(dev "pm install -r $tmp; rm -f $tmp")
  adb_reconnect
  grep . <<<"$out" | tail -1
  [[ $out == *Success* ]]
}

name_of() { app_name "$1" | grep . || echo "$1"; }

if [[ $STATUS == 1 ]]; then
  step "apps"
  wanted="$STORE_APPS $VPN_APPS org.smarttube.stable com.amazon.firebat"
  [[ $AUDIFY == 1 ]] && wanted="$wanted $AUDIFY_PKG"
  for p in $(printf '%s\n' $wanted | awk '!seen[$0]++'); do
    if present "$p"; then printf '  %-10s %s\n' ok "$(name_of "$p")"
    else printf '  %-10s %s (%s)\n' missing "$(name_of "$p")" "$p"; fi
  done
  while read -r p; do
    case " $wanted tv.dumbtv.home tv.dontv.vpnguard dnsfilter.android " in *" $p "*) continue ;; esac
    [[ $p == *.overlay.* ]] && continue
    printf '  %-10s %s (%s)\n' other "$(name_of "$p")" "$p"
  done < <(dev 'pm list packages -3' | tr -d '\r' | sed -n 's/^package://p' | sort)
  note "other = not in the profile, left alone"
  exit 0
fi

step "Appstore apps"
opened=0
for p in $STORE_APPS; do
  if present "$p"; then printf '  %-46s installed\n' "$(name_of "$p")"; continue; fi
  if [[ $DRY_RUN == 1 ]]; then note "[dry-run] open the Appstore page of $(name_of "$p")"; continue; fi
  opened=1
  dev "am start -a android.intent.action.VIEW -d 'amzn://apps/android?p=$p'" >/dev/null
  note "on the TV: press Get for $(name_of "$p") (waiting up to ${STORE_WAIT_SECONDS:-180} s)"
  end=$(( $(date +%s) + ${STORE_WAIT_SECONDS:-180} ))
  while ! present "$p" && [[ $(date +%s) -lt $end ]]; do sleep 5; done
  if present "$p"; then printf '  %-46s installed\n' "$(name_of "$p")"
  else printf '  %-46s MISSING, install it later and run setup again\n' "$(name_of "$p")"; fi
done

if [[ $AUDIFY == 1 ]]; then
  step "Audify"
  if present $AUDIFY_PKG; then note "installed"
  elif [[ $DRY_RUN == 1 ]]; then note "[dry-run] download $AUDIFY_URL, check it and install it"
  else
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/dontv-apps.XXXXXX") || die "could not create a temp dir"
    trap 'rm -rf "$WORK"' EXIT
    fetch "$WORK/audify.apk" "$AUDIFY_URL" || die "could not download $AUDIFY_URL"
    got=$(file_sha256 "$WORK/audify.apk")
    [[ $got == "$AUDIFY_SHA256" ]] || die "checksum mismatch for $AUDIFY_URL (got $got) — not installing"
    out=$(install_apk "$WORK/audify.apk")
    present $AUDIFY_PKG || die "Audify did not install: $out"
    note "installed (checksum ok)"
  fi
fi
if [[ $TIVIMATE == 1 ]]; then
  step "TiviMate"
  if [[ $DRY_RUN == 1 ]]; then note "[dry-run] download $TM_URL and install it unless the TV has that version"
  else
    [[ -n ${WORK:-} ]] || WORK=$(mktemp -d "${TMPDIR:-/tmp}/dontv-apps.XXXXXX") || die "could not create a temp dir"
    trap 'rm -rf "$WORK"' EXIT
    had=0; present $TM_PKG && had=1
    if ! fetch "$WORK/tivimate.apk" "$TM_URL"; then
      [[ $had == 1 ]] || die "could not download $TM_URL"
      note "could not download the latest version, keeping the installed one"
    else
      on_tv=$(dev "sha256sum \$(pm path $TM_PKG | head -1 | cut -d: -f2)" | awk '{print $1; exit}')
      if [[ $had == 1 && $on_tv == "$(file_sha256 "$WORK/tivimate.apk")" ]]; then note "already the latest version"
      else
        if out=$(install_apk "$WORK/tivimate.apk"); then note "latest version installed"
        elif present $TM_PKG; then note "not updated, keeping the installed one: $out"
        else die "TiviMate did not install: $out"; fi
      fi
    fi
  fi
fi
# Only to leave the Appstore: somebody may be watching.
[[ $opened == 0 ]] || dev input keyevent KEYCODE_HOME >/dev/null
exit 0
