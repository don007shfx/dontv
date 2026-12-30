#!/usr/bin/env bash
# Proton VPN connects by itself when one of VPN_APPS opens. A small helper on the TV
# (vpnguard/, no internet permission) sees which app is in front and presses Connect on
# Proton's own widget. With VPN_SWAP=1 it also starts the update blocker the rest of the time.
# Usage: ./scripts/vpn.sh [--dry-run] [-y] | status | off
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
MODE=on; args=()
for a in "$@"; do case $a in status|off) MODE=$a ;; *) args+=("$a") ;; esac; done
parse_flags ${args[@]+"${args[@]}"}
need_device
load_conf
PROTON=ch.protonvpn.android
APK=$ROOT/vpnguard/dontv-vpnguard.apk

if [[ $MODE == status ]]; then
  note "apps        $(dev1 settings get global dontv_vpn_apps)"
  note "guard       $(vpnguard_bound && echo running || echo "not running")"
  note "vpn now     $(vpn_owner)"
  exit 0
fi

if [[ $MODE == off ]]; then
  confirm "Stop connecting Proton VPN by itself on $SERIAL?" || die "cancelled"
  vpnguard_service off
  acmd settings delete global dontv_vpn_apps >/dev/null
  acmd settings delete global dontv_vpn_filter >/dev/null
  acmd appwidget revokebind --package $VPNGUARD_PKG --user 0 >/dev/null
  note "off. The update blocker no longer starts by itself: ./scripts/dnsfilter.sh with VPN_SWAP=0 sets that up again"
  exit 0
fi

if [[ -z $VPN_APPS ]]; then note "VPN_APPS is empty: Proton VPN is left to you"; exit 0; fi
[[ $SDK -ge 28 ]] || die "$(fireos_name) refuses accessibility services, which this needs"
for p in $VPN_APPS; do
  [[ $p =~ ^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$ ]] || die "VPN_APPS: '$p' is not a package name"
done
# shellcheck disable=SC1091
source "$ROOT/vpnguard/version.env"
[[ $(file_sha256 "$APK") == "$APK_SHA256" ]] || die "vpnguard/dontv-vpnguard.apk does not match its checksum"

step "Proton VPN for chosen apps"
for p in $VPN_APPS; do
  note "$(printf '%-24s %s' "$(app_name "$p" | grep . || echo "$p")" "$(present "$p" && echo installed || echo "not installed yet; works once it is")")"
done
if [[ $DRY_RUN == 0 ]]; then confirm "Set this up on $SERIAL?" || die "cancelled"; fi

if [[ $DRY_RUN == 1 ]]; then note "[dry-run] adb install -r vpnguard/dontv-vpnguard.apk"
else
  out=$("$ADB" -s "$SERIAL" install -r "$APK" 2>&1 | tail -1)
  adb_reconnect
  have=$(dev "dumpsys package $VPNGUARD_PKG" | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p' | head -1)
  [[ $have == "$VERSION_CODE" ]] || die "the VPN guard did not install: $out"
fi
acmd appwidget grantbind --package $VPNGUARD_PKG --user 0 >/dev/null
acmd dumpsys deviceidle whitelist +$VPNGUARD_PKG >/dev/null
acmd dumpsys deviceidle whitelist +$PROTON >/dev/null
# Android's VPN consent, for both. Without it each change of hands would show a dialog.
acmd appops set $PROTON ACTIVATE_VPN allow >/dev/null
# An always-on VPN cannot be replaced, so neither may hold it.
if [[ $VPN_SWAP == 1 ]]; then acmd settings delete secure always_on_vpn_app >/dev/null; fi
acmd settings put global dontv_vpn_apps "$(printf '%s\n' $VPN_APPS | paste -sd, -)" >/dev/null
# dnsfilter.sh turns this on once the blocker is set up; one set up before stays on.
[[ $VPN_SWAP == 1 ]] || acmd settings put global dontv_vpn_filter 0 >/dev/null
vpnguard_service on
if [[ $DRY_RUN == 0 ]]; then
  for _ in $(seq 1 15); do vpnguard_bound && break; sleep 1; done
  vpnguard_bound || die "Fire OS did not start the VPN guard; if parental controls are on, turn them off and run this again"
  note "the VPN guard is running"
fi
present $PROTON || note "Proton VPN is not installed yet"
note "Proton VPN must be opened and signed in once on each TV; that part needs you"
