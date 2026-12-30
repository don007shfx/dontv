#!/usr/bin/env bash
# Installs the apps the profile asks for: STORE_APPS from the Amazon Appstore, AuraMusic from
# its GitHub release. An app that is already there is left as it is.
# Usage: ./scripts/apps.sh [--status] [--dry-run] [-y]
#   --status  only list what is installed, what is missing, and what is not in the profile
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
STATUS=0; args=()
for a in "$@"; do case $a in --status) STATUS=1 ;; *) args+=("$a") ;; esac; done
parse_flags ${args[@]+"${args[@]}"}
need_device
load_conf

AURA_PKG=com.auramusic.app
AURA_URL=https://github.com/TeamAuraMusic/AuraMusic/releases/download/v3.3.0/AuraMusic-Tv.apk
# Pinned: this hash identifies the exact build. Update it together with the URL.
AURA_SHA256=1e943d58852284119162fb89946d81b9dcdbed50ee2589505063f1fa60d1cc7b

name_of() { app_name "$1" | grep . || echo "$1"; }

if [[ $STATUS == 1 ]]; then
  step "apps"
  wanted="$STORE_APPS $VPN_APPS org.smarttube.stable com.amazon.firebat"
  [[ $AURAMUSIC == 1 ]] && wanted="$wanted $AURA_PKG"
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
for p in $STORE_APPS; do
  if present "$p"; then printf '  %-46s installed\n' "$(name_of "$p")"; continue; fi
  if [[ $DRY_RUN == 1 ]]; then note "[dry-run] open the Appstore page of $(name_of "$p")"; continue; fi
  dev "am start -a android.intent.action.VIEW -d 'amzn://apps/android?p=$p'" >/dev/null
  note "on the TV: press Get for $(name_of "$p") (waiting up to ${STORE_WAIT_SECONDS:-180} s)"
  end=$(( $(date +%s) + ${STORE_WAIT_SECONDS:-180} ))
  while ! present "$p" && [[ $(date +%s) -lt $end ]]; do sleep 5; done
  if present "$p"; then printf '  %-46s installed\n' "$(name_of "$p")"
  else printf '  %-46s MISSING, install it later and run setup again\n' "$(name_of "$p")"; fi
done

if [[ $AURAMUSIC == 1 ]]; then
  step "AuraMusic"
  if present $AURA_PKG; then note "installed"
  elif [[ $DRY_RUN == 1 ]]; then note "[dry-run] download $AURA_URL, check it and install it"
  else
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/dontv-apps.XXXXXX") || die "could not create a temp dir"
    trap 'rm -rf "$WORK"' EXIT
    fetch "$WORK/auramusic.apk" "$AURA_URL" || die "could not download $AURA_URL"
    got=$(file_sha256 "$WORK/auramusic.apk")
    [[ $got == "$AURA_SHA256" ]] || die "checksum mismatch for $AURA_URL (got $got) — not installing"
    out=$("$ADB" -s "$SERIAL" install -r "$WORK/auramusic.apk" 2>&1 | tail -1)
    adb_reconnect
    present $AURA_PKG || die "AuraMusic did not install: $out"
    note "installed (checksum ok)"
  fi
fi
[[ $DRY_RUN == 1 ]] || dev input keyevent KEYCODE_HOME >/dev/null
exit 0
