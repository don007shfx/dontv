#!/usr/bin/env bash
# Finds the Fire TVs on this network. Changes nothing on them.
# Usage: ./scripts/find.sh [--network A.B.C]
# Prints one line per TV, tab separated: ip:port, name, model, state. State is
#   ready     this computer may already use ADB on it
#   allow     ADB is on; the TV will ask to allow this computer
#   off       a Fire TV with ADB debugging turned off (or one that has no ADB)
#   unknown   something with ADB on that has not said what it is: a Fire TV or another device
# Two searches run side by side: a question to the whole network that Fire TVs answer with
# their name (SSDP, the way phones find a TV to cast to), and a look at each address that
# shares the first three numbers with this computer, for TVs that did not answer.
set -uo pipefail
ADB=${ADB:-adb}
NET=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --network) NET=${2:-}; NET=${NET%/24}
      [[ $NET =~ ^([0-9]+\.[0-9]+\.[0-9]+)(\.[0-9]+)?$ ]] || { echo "usage: find.sh [--network A.B.C]" >&2; exit 2; }
      NET=${BASH_REMATCH[1]}; shift 2 ;;
    *) echo "usage: find.sh [--network A.B.C]" >&2; exit 2 ;;
  esac
done
command -v curl >/dev/null || { echo "error: curl not found" >&2; exit 1; }
WORK=$(mktemp -d) || exit 1
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1  # relative names: a Windows curl cannot read /tmp paths from a config file

# This computer's address on the network it uses for the internet. Nothing is sent.
me=$(perl -MIO::Socket::INET -e '
  my $s = IO::Socket::INET->new(Proto => "udp", PeerAddr => "198.51.100.1", PeerPort => 9) or exit;
  print $s->sockhost' 2>/dev/null)
[[ -n $NET ]] || NET=${me%.*}
[[ -n $NET ]] || { echo "error: this computer has no network address; try --network A.B.C" >&2; exit 1; }
echo "  searching $NET.1-254, and asking the whole network for Fire TVs..." >&2

if [[ -n $me ]]; then
  perl -MIO::Socket::INET -MIO::Select -MSocket -e '
    my $s = IO::Socket::INET->new(Proto => "udp", LocalAddr => $ARGV[0]) or exit;
    setsockopt($s, 0, $^O eq "linux" ? 32 : 9, inet_aton($ARGV[0]));
    my $to = sockaddr_in(1900, inet_aton("239.255.255.250"));
    my $q = join "\r\n", "M-SEARCH * HTTP/1.1", "HOST: 239.255.255.250:1900", "MAN: \"ssdp:discover\"",
      "MX: 2", "ST: urn:dial-multiscreen-org:service:dial:1", "", "";
    my ($sel, $end, $next, %seen) = (IO::Select->new($s), time + 5, 0);
    while (time < $end) {
      if (time >= $next && $end - time > 2) { send $s, $q, 0, $to; $next = time + 1 }
      next unless $sel->can_read(0.5);
      my $from = recv($s, my $m, 4096, 0) or next;
      my $ip = inet_ntoa((sockaddr_in($from))[1]);
      # Only a page on the device that answered; the text goes into a curl config file.
      next unless $m =~ m{^LOCATION:\s*(http://\Q$ip\E:\d+/[\w./-]*)\s*$}im;
      print "$1\n" unless $seen{$1}++;
    }' "$me" 2>/dev/null >announced &
fi
# 60000 is where a Fire TV describes itself; 5555 is ADB.
curl -s -Z --parallel-max 256 --connect-timeout 2 -m 3 -w '%{url_effective} %{time_connect}\n' \
  -o 'scan-#1.xml' "http://$NET.[1-254]:60000/dd.xml" \
  -o 'adb-#1.out' "http://$NET.[1-254]:5555/" </dev/null 2>/dev/null >scan
wait
awk '$1 ~ /:5555\// && $2 + 0 > 0 {split($1, a, /[\/:]+/); print a[2]}' scan >adb-on

n=0
: >announced.cfg
while IFS= read -r url; do
  n=$((n + 1))
  ip=${url#http://}; ip=${ip%%:*}
  printf 'url = "%s"\noutput = "said-%s-%s.xml"\n' "$url" "$ip" "$n" >>announced.cfg
  # An address outside the range above has not been checked for ADB yet.
  [[ $ip == "$NET".* ]] || printf 'url = "http://%s:5555/"\noutput = "adb-%s.out"\n' "$ip" "$n" >>announced.cfg
done < <(cat announced 2>/dev/null)
if [[ $n -gt 0 ]]; then
  curl -s -Z --connect-timeout 2 -m 4 -w '%{url_effective} %{time_connect}\n' -K announced.cfg </dev/null 2>/dev/null |
    awk '$1 ~ /:5555\// && $2 + 0 > 0 {split($1, a, /[\/:]+/); print a[2]}' >>adb-on
fi

# Names come from the network, so nothing but printable text is kept.
clean() { tr -d '\r' | tr '\t\n' '  ' | tr -d '\000-\037\177' | sed 's/  *$//'; }
field() {
  sed -n "s/.*<$1>\([^<]*\)<.*/\1/p" "$2" | head -1 |
    sed "s/&apos;/'/g; s/&#39;/'/g; s/&quot;/\"/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g" | clean
}
"$ADB" devices </dev/null 2>/dev/null | tr -d '\r' >devices
adb_state() { awk -v s="$1:5555" '$1 == s {print $2}' devices; }

: >found
for f in said-*.xml scan-*.xml; do
  [[ -s $f ]] || continue
  case $f in said-*) ip=${f#said-}; ip=${ip%-*} ;; *) ip=${f#scan-}; ip=$NET.${ip%.xml} ;; esac
  model=$(field modelName "$f")
  [[ $(field manufacturer "$f") == Amazon* && $model == AFT* ]] || continue  # not an Echo or another brand
  grep -q "^$ip:" found && continue
  state=off
  if grep -qxF "$ip" adb-on; then state=allow; [[ $(adb_state "$ip") == device ]] && state=ready; fi
  printf '%s:5555\t%s\t%s\t%s\n' "$ip" "$(field friendlyName "$f")" "$model" "$state" >>found
done

# ADB is on but nothing described itself: ask over ADB. This may show the Allow question there.
limit=()
if timeout --version 2>/dev/null | grep -q GNU; then limit=(timeout 6); fi  # see adb_connect in lib.sh
ask() {
  local tv=$1:5555 had about maker model name
  had=$(adb_state "$1")
  [[ $had == device ]] || ${limit[@]+"${limit[@]}"} "$ADB" connect "$tv" >/dev/null 2>&1 </dev/null
  about=$(${limit[@]+"${limit[@]}"} "$ADB" -s "$tv" shell \
    'getprop ro.product.manufacturer; getprop ro.product.model; settings get global device_name' </dev/null 2>/dev/null | tr -d '\r')
  { read -r maker; read -r model; read -r name; } <<<"$about"
  if [[ $maker == Amazon ]]; then
    [[ $name == null ]] && name=""
    printf '%s\t%s\t%s\tready\n' "$tv" "$(clean <<<"$name")" "$(clean <<<"$model")"
    return
  fi
  [[ -n $had ]] || "$ADB" disconnect "$tv" >/dev/null 2>&1 </dev/null
  [[ -n $maker ]] || printf '%s\t\t\tunknown\n' "$tv"  # another brand is left out
}
i=0
while IFS= read -r ip; do
  grep -q "^$ip:" found && continue
  i=$((i + 1))
  ask "$ip" >"asked-$i" &
done < <(sort -u adb-on)
wait
cat asked-* >>found 2>/dev/null
sort -t. -k1,1n -k2,2n -k3,3n -k4,4n found
