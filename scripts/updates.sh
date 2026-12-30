#!/usr/bin/env bash
# Blocks Fire OS updates, or lets them through for a while.
# Usage: ./scripts/updates.sh status | allow | block   [--dry-run] [-y]
#   allow  turns the update blocker off and lets the updater run, until `block`
#   block  puts both back; run ./scripts/repair.sh too if an update was installed
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
MODE=status; args=()
for a in "$@"; do case $a in status|allow|block) MODE=$a ;; *) args+=("$a") ;; esac; done
parse_flags ${args[@]+"${args[@]}"}
need_device
need_supported_fireos
load_conf
FILTER=dnsfilter.android
UPDATERS="com.amazon.device.software.ota com.amazon.device.software.ota.override"

if [[ $MODE == status ]]; then
  line=$(dev "ping -c1 -W2 softwareupdates.amazon.com" | head -1)
  case $line in
    *127.0.0.1*|*0.0.0.0*) note "updates are blocked (the update server is unreachable from the TV)" ;;
    *) note "updates are NOT blocked right now; the VPN slot is held by: $(vpn_owner)" ;;
  esac
  exit 0
fi

if [[ $MODE == allow ]]; then
  confirm "Let Fire OS update itself on $SERIAL?" || die "cancelled"
  # The guard first, or it would start the blocker again.
  acmd settings put global dontv_vpn_filter 0 >/dev/null
  for p in $UPDATERS; do present "$p" && bg_on "$p"; done
  # Last: stopping a VPN can cut a network adb session.
  if present $FILTER; then acmd pm disable-user --user 0 $FILTER >/dev/null; fi
  [[ $DRY_RUN == 1 ]] || { sleep 3; adb_reconnect; }
  note "updates are allowed: Settings > My Fire TV > About > Check for Updates"
  note "afterwards: ./scripts/updates.sh block, then ./scripts/repair.sh"
  exit 0
fi

present $FILTER || die "the update blocker is not on this TV; run ./scripts/dnsfilter.sh"
for p in $UPDATERS; do present "$p" && { bg_off "$p"; acmd am force-stop "$p" >/dev/null; }; done
acmd pm enable --user 0 $FILTER >/dev/null
if [[ $VPN_SWAP == 1 ]]; then
  acmd settings put global dontv_vpn_filter 1 >/dev/null
  acmd input keyevent KEYCODE_HOME >/dev/null
  if [[ $DRY_RUN == 0 ]]; then
    for _ in $(seq 1 15); do [[ $(vpn_owner) == "$FILTER" ]] && break; sleep 3; done
    adb_reconnect
    [[ $(vpn_owner) == "$FILTER" ]] || die "the update blocker did not start; reboot the TV and run ./scripts/verify.sh"
  fi
  note "updates are blocked"
else
  acmd settings put secure always_on_vpn_app $FILTER >/dev/null
  note "reboot the TV to start the blocker"
fi
