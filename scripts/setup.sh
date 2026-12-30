#!/usr/bin/env bash
# The standard setup, one command per TV: debloat, home screen, apps, Proton VPN for the
# chosen apps, and updates blocked. What it does is in profiles/standard.conf.
# Safe to run again: it only does what is missing. About 10 minutes, and the TV reboots twice.
# Usage: ./scripts/setup.sh [--dry-run] [-y] [--profile FILE] [--network A.B.C]
#        ./scripts/setup.sh <tv-ip>[:port] [--dry-run] [-y] [--profile FILE]
#        ./scripts/setup.sh <tv-ip>[:port] [--profile FILE] <script> [its flags]
# The first form finds the Fire TVs on the network (find.sh) and asks which to set up, one
# after another; --network looks at another range of addresses. The last form runs one script (health, repair, updates allow, ...) with that TV's profile
# and record.
set -uo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$DIR/.." && pwd)
ADB=${ADB:-adb}
TV=""; FLAGS=(); DRY=0; PROFILE=$ROOT/profiles/standard.conf; ONLY=""; NET=()
usage() { echo "usage: setup.sh [<tv-ip>[:port]] [--dry-run] [-y] [--profile FILE] [--network A.B.C] [<script> [flags]]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case $1 in
    --dry-run) DRY=1; FLAGS+=("$1"); shift ;;
    -y|--yes) FLAGS+=("$1"); shift ;;
    --profile) [[ $# -ge 2 && -f $2 ]] || usage; PROFILE=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); shift 2 ;;
    --network) [[ $# -ge 2 ]] || usage; NET=(--network "$2"); shift 2 ;;
    -*) usage ;;
    *)
      if [[ -z $TV ]]; then TV=$1; shift; continue; fi
      ONLY=${1%.sh}; shift
      [[ $ONLY =~ ^[a-z][a-z-]*$ && $ONLY != setup && -f $DIR/$ONLY.sh ]] || { echo "error: no script named $ONLY in scripts/" >&2; exit 2; }
      break ;;
  esac
done
command -v "$ADB" >/dev/null || { echo "error: adb not found; install Android platform-tools" >&2; exit 1; }

limit=()
if timeout --version 2>/dev/null | grep -q GNU; then limit=(timeout 15); fi  # see adb_connect in lib.sh
tv_state() { "$ADB" devices </dev/null 2>/dev/null | tr -d '\r' | awk -v s="$1" '$1 == s {print $2}'; }
connect_tv() {
  local tv=$1 state="" told=0
  for _ in $(seq 1 30); do
    state=$(tv_state "$tv")
    [[ $state == device ]] && return 0
    if [[ $state != unauthorized ]]; then ${limit[@]+"${limit[@]}"} "$ADB" connect "$tv" >/dev/null 2>&1 </dev/null || true; state=$(tv_state "$tv"); fi
    [[ $state == device ]] && return 0
    if [[ $state == unauthorized && $told == 0 ]]; then
      echo "  on the TV at $tv: tick \"Always allow from this computer\" and choose Allow"; told=1
    fi
    sleep "${SETUP_POLL_SECONDS:-3}"
  done
  echo "error: cannot reach $tv (${state:-no answer}). $ADB_HELP" >&2
  return 1
}
ADB_HELP="Turn on ADB debugging on the TV:
  Settings > My Fire TV > About, press OK on the name 7 times, then Developer Options"

# No address given: find the TVs, let the owner pick, then run this script once per TV.
choose_tvs() {
  local tv name model state line answer n i ok tvs names sure picked=() results=() failed=0 rc
  while true; do
    printf '\n\033[1mfind Fire TVs\033[0m\n'
    line=$("$DIR/find.sh" ${NET[@]+"${NET[@]}"}) || exit 1
    tvs=(); names=(); sure=(); n=0
    echo
    while IFS='|' read -r tv name model state; do
      [[ -n $tv ]] || continue
      name=${name:-(no name)}
      case $state in
        ready) state="ready" ;;
        allow) state="will ask you to press Allow on the TV" ;;
        unknown) state="ADB is on, but may not be a Fire TV: press Allow on it, then r" ;;
        *) printf '   -  %-16s %-28s %-10s %s\n' "${tv%:5555}" "$name" "$model" "ADB debugging is off"; continue ;;
      esac
      n=$((n + 1)); tvs[n]=$tv; names[n]=$name
      [[ $state == ADB* ]] || sure+=("$n")
      printf '  %2d  %-16s %-28s %-10s %s\n' "$n" "${tv%:5555}" "$name" "$model" "$state"
    done < <(tr '|\t' '/|' <<<"$line")
    [[ -n $line ]] || echo "  none found"
    echo
    echo "  A TV is missing? Wake it with the remote. If this computer is on a VPN, turn that off."
    [[ $line != *$'\toff'* && -n $line ]] || echo "  $ADB_HELP"
    echo
    while true; do
      if [[ $n -gt 0 ]]; then printf 'Which TVs? Numbers such as "1 3", "all", "r" to search again, Enter to quit: '
      else printf '"r" to search again, Enter to quit: '; fi
      read -r answer || answer=""
      answer=$(tr ',A-Z' ' a-z' <<<"$answer")
      picked=(); ok=1
      case ${answer// /} in
        ''|q) echo; echo "nothing was changed"; exit 0 ;;
        r) continue 2 ;;
        all)  # only what is known to be a Fire TV
          picked=(${sure[@]+"${sure[@]}"})
          [[ ${#picked[@]} -gt 0 ]] || echo "  none of these is known to be a Fire TV; pick by number" ;;
        *)
          for i in $answer; do
            [[ $i =~ ^[1-9][0-9]?$ && $i -le $n ]] || { echo "  no TV number $i"; ok=0; break; }
            [[ " ${picked[*]-} " == *" $i "* ]] || picked+=("$i")
          done ;;
      esac
      [[ $ok == 1 && ${#picked[@]} -gt 0 ]] && break 2
    done
  done

  if [[ ${#picked[@]} -gt 1 && $DRY == 0 && " ${FLAGS[*]-} " != *" -y "* && " ${FLAGS[*]-} " != *" --yes "* ]]; then
    echo
    echo "Each TV asks before it changes things. Without questions, the apps in REMOVE_EXTRA"
    echo "(${PROFILE#"$ROOT"/}) are uninstalled with their logins and data, and each TV reboots twice."
    printf 'Set up all %s without questions? [y/N] ' "${#picked[@]}"
    read -r answer || answer=""
    [[ $answer == [yY]* ]] && FLAGS+=(-y)
  fi

  # Every Allow question first, so nobody has to come back for the third TV half an hour later.
  printf '\n\033[1mconnect\033[0m\n'
  local reached=()
  for i in "${picked[@]}"; do
    if connect_tv "${tvs[i]}"; then echo "  ok ${names[i]} (${tvs[i]%:5555})"; reached+=("$i")
    else results+=("not reached  ${names[i]} (${tvs[i]%:5555})"); failed=1; fi
  done
  for i in ${reached[@]+"${reached[@]}"}; do
    printf '\n\033[1m=== %s (%s)\033[0m\n' "${names[i]}" "${tvs[i]%:5555}"
    "$DIR/setup.sh" "${tvs[i]}" --profile "$PROFILE" ${FLAGS[@]+"${FLAGS[@]}"}
    rc=$?
    if [[ $rc == 0 ]]; then results+=("ok           ${names[i]} (${tvs[i]%:5555})")
    else results+=("see above    ${names[i]} (${tvs[i]%:5555})"); failed=1; fi
  done
  printf '\n\033[1mall TVs\033[0m\n'
  printf '  %s\n' "${results[@]}"
  exit $failed
}
[[ -n $TV ]] || choose_tvs
[[ $TV == *:* ]] || TV=$TV:5555

printf '\n\033[1mconnect\033[0m\n'
connect_tv "$TV" || exit 1

# One folder per TV, so each keeps its own snapshot and record for repair.sh and restore.sh.
for _ in 1 2 3; do  # adb drops a call now and then, see dev in lib.sh
  serial=$("$ADB" -s "$TV" shell getprop ro.serialno </dev/null 2>/dev/null | tr -d '\r')
  [[ -z $serial ]] || break
done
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
