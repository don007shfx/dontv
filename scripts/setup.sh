#!/usr/bin/env bash
# The standard setup, one command per TV: debloat, home screen, apps, Proton VPN for the
# chosen apps, and updates blocked. What it does is in profiles/standard.conf.
# Safe to run again: it only does what is missing. About 10 minutes, and the TV reboots twice.
# Usage: ./scripts/setup.sh <tv-ip>[:port] [--dry-run] [-y] [--profile FILE]
#        ./scripts/setup.sh <tv-ip>[:port] [--profile FILE] <script> [its flags]
# The second form runs one script (health, repair, updates allow, ...) with that TV's profile
# and record.
set -uo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$DIR/.." && pwd)
ADB=${ADB:-adb}
TV=""; FLAGS=(); DRY=0; PROFILE=$ROOT/profiles/standard.conf; ONLY=""
usage() { echo "usage: setup.sh <tv-ip>[:port] [--dry-run] [-y] [--profile FILE] [<script> [flags]]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case $1 in
    --dry-run) DRY=1; FLAGS+=("$1"); shift ;;
    -y|--yes) FLAGS+=("$1"); shift ;;
    --profile) [[ $# -ge 2 && -f $2 ]] || usage; PROFILE=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); shift 2 ;;
    -*) usage ;;
    *)
      if [[ -z $TV ]]; then TV=$1; shift; continue; fi
      ONLY=${1%.sh}; shift
      [[ $ONLY =~ ^[a-z][a-z-]*$ && $ONLY != setup && -f $DIR/$ONLY.sh ]] || { echo "error: no script named $ONLY in scripts/" >&2; exit 2; }
      break ;;
  esac
done
[[ -n $TV ]] || usage
[[ $TV == *:* ]] || TV=$TV:5555
command -v "$ADB" >/dev/null || { echo "error: adb not found; install Android platform-tools" >&2; exit 1; }

printf '\n\033[1mconnect\033[0m\n'
limit=()
if timeout --version 2>/dev/null | grep -q GNU; then limit=(timeout 15); fi  # see adb_connect in lib.sh
tv_state() { "$ADB" devices </dev/null 2>/dev/null | tr -d '\r' | awk -v s="$TV" '$1 == s {print $2}'; }
told=0
for _ in $(seq 1 30); do
  state=$(tv_state)
  [[ $state == device ]] && break
  if [[ $state != unauthorized ]]; then ${limit[@]+"${limit[@]}"} "$ADB" connect "$TV" >/dev/null 2>&1 </dev/null || true; state=$(tv_state); fi
  [[ $state == device ]] && break
  if [[ $state == unauthorized && $told == 0 ]]; then
    echo "  on the TV: tick \"Always allow from this computer\" and choose Allow"; told=1
  fi
  sleep "${SETUP_POLL_SECONDS:-3}"
done
[[ $state == device ]] || {
  echo "error: cannot reach $TV (${state:-no answer}). Turn on ADB debugging on the TV:" >&2
  echo "  Settings > My Fire TV > About, press OK on the name 7 times, then Developer Options" >&2
  exit 1
}

# One folder per TV, so each keeps its own snapshot and record for repair.sh and restore.sh.
serial=$("$ADB" -s "$TV" shell getprop ro.serialno </dev/null | tr -d '\r')
[[ $serial =~ ^[A-Za-z0-9._-]+$ ]] || { echo "error: could not read the TV's serial number" >&2; exit 1; }
export ADB ADB_SERIAL=$TV CONF=$PROFILE REPORT=$ROOT/report/$serial
echo "  $("$ADB" -s "$TV" shell getprop ro.product.model </dev/null | tr -d '\r') at $TV, profile ${PROFILE#"$ROOT"/}"

if [[ -n $ONLY ]]; then
  exec "$DIR/$ONLY.sh" ${FLAGS[@]+"${FLAGS[@]}"} ${@+"$@"}
fi

run() { "$DIR/$1.sh" ${FLAGS[@]+"${FLAGS[@]}"}; }
"$DIR/preflight.sh" || exit 1
for s in debloat lockdown launcher youtube apps vpn dnsfilter; do
  run $s || { echo "error: $s.sh stopped (see above). Fix that and run setup again; finished steps are quick." >&2; exit 1; }
done
[[ $DRY == 1 ]] && { echo; echo "dry-run: nothing was changed"; exit 0; }
"$DIR/verify.sh"
rc=$?
"$DIR/apps.sh" --status
exit $rc
