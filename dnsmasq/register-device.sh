#!/bin/bash
# register-device.sh — register an IoT device with dnsmasq
#
# Appends a static DHCP reservation to dhcp-hosts.conf and (by default) a
# split-DNS A record to dns-hosts.conf. Does NOT commit, scp, or reload —
# operator runs the usual commit + sync-to-rpi-dns01 flow after reviewing
# the diff.
#
# Usage:
#   ./register-device.sh <name>-<type> <mac> [--ip 192.168.3.X] [--no-dns] [--dry-run] [--force]
#
# See README-register-device.md for the full onboarding workflow.

set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
DNSMASQ_CONF="$SCRIPT_DIR/dnsmasq.conf"
DHCP_HOSTS_FILE="$SCRIPT_DIR/dhcp-hosts.conf"
DNS_HOSTS_FILE="$SCRIPT_DIR/dns-hosts.conf"
IP_PREFIX="192.168.3"
IP_RANGE_START=10
IP_RANGE_END=99

usage() {
  cat <<EOF
Usage: $(basename "$0") <name>-<type> <mac> [options]

Arguments:
  <name>-<type>   lowercase, dash-separated (e.g. xmastree-switch, livingroom-plug)
  <mac>           aa:bb:cc:dd:ee:ff (case-insensitive)

Options:
  --ip IP         pin a specific IP in ${IP_PREFIX}.${IP_RANGE_START}-${IP_RANGE_END} (default: next free)
  --no-dns        only write the DHCP reservation, skip the DNS A record
  --dry-run       print what would be written; don't modify files
  --force         override MAC/hostname conflict check
  -h, --help      this message

Writes to dhcp-hosts.conf (+ dns-hosts.conf unless --no-dns). Commit + scp to rpi-dns01 after.
EOF
}

# --- parse args ---
NAME=""
MAC=""
PINNED_IP=""
NO_DNS=0
DRY_RUN=0
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ip)      PINNED_IP="${2:-}"; shift 2 ;;
    --no-dns)  NO_DNS=1;  shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --force)   FORCE=1;   shift ;;
    -h|--help) usage; exit 0 ;;
    -*)        echo "Error: unknown flag '$1'" >&2; usage >&2; exit 1 ;;
    *)
      if   [[ -z "$NAME" ]]; then NAME="$1"
      elif [[ -z "$MAC"  ]]; then MAC="$1"
      else echo "Error: unexpected argument '$1'" >&2; exit 1
      fi
      shift ;;
  esac
done

if [[ -z "$NAME" || -z "$MAC" ]]; then
  echo "Error: <name>-<type> and <mac> are required" >&2
  usage >&2
  exit 1
fi

# --- validate ---
MAC="${MAC,,}"  # normalize to lowercase

if ! [[ "$NAME" =~ ^[a-z0-9]+-[a-z]+$ ]]; then
  echo "Error: name '$NAME' must match /^[a-z0-9]+-[a-z]+$/ (e.g. xmastree-switch)" >&2
  exit 1
fi

if ! [[ "$MAC" =~ ^([0-9a-f]{2}:){5}[0-9a-f]{2}$ ]]; then
  echo "Error: MAC '$MAC' must match aa:bb:cc:dd:ee:ff" >&2
  exit 1
fi

for f in "$DNSMASQ_CONF" "$DHCP_HOSTS_FILE" "$DNS_HOSTS_FILE"; do
  if [[ ! -f "$f" ]]; then
    echo "Error: $f not found" >&2
    exit 1
  fi
done

# --- conflict check ---
# MAC: any line in dhcp-hosts.conf matching this MAC.
if [[ $FORCE -eq 0 ]] && grep -qi "^dhcp-host=${MAC}," "$DHCP_HOSTS_FILE"; then
  existing=$(grep -i "^dhcp-host=${MAC}," "$DHCP_HOSTS_FILE" | head -1)
  echo "Error: MAC $MAC already registered. Existing entry:" >&2
  echo "  $existing" >&2
  echo "Use --force to override." >&2
  exit 1
fi

# Name: any field exact-match across dhcp-hosts.conf and dns-hosts.conf
# (covers dhcp-host hostnames, host-record names/aliases, and address=/local= names).
if [[ $FORCE -eq 0 ]]; then
  existing=$(awk -F'[,/=]' -v n="$NAME" \
    '/^(dhcp-host|host-record|address|local)=/ { for(i=1;i<=NF;i++) if($i == n) { print FILENAME ": " $0; exit } }' \
    "$DHCP_HOSTS_FILE" "$DNS_HOSTS_FILE")
  if [[ -n "$existing" ]]; then
    echo "Error: name '$NAME' already registered. Existing entry:" >&2
    echo "  $existing" >&2
    echo "Use --force to override." >&2
    exit 1
  fi
fi

# --- collect used IPs in our subnet (main conf + both scripted files) ---
USED_IPS=$(grep -hE "^(dhcp-host|host-record|address)=" \
  "$DNSMASQ_CONF" "$DHCP_HOSTS_FILE" "$DNS_HOSTS_FILE" 2>/dev/null \
  | grep -oE "${IP_PREFIX//./\\.}\.[0-9]+" \
  | sort -u || true)

# --- pick IP ---
if [[ -n "$PINNED_IP" ]]; then
  if ! [[ "$PINNED_IP" =~ ^${IP_PREFIX//./\\.}\.([0-9]+)$ ]]; then
    echo "Error: --ip must be of the form ${IP_PREFIX}.X" >&2
    exit 1
  fi
  octet="${BASH_REMATCH[1]}"
  if (( octet < IP_RANGE_START || octet > IP_RANGE_END )); then
    echo "Error: --ip $PINNED_IP must be in ${IP_PREFIX}.${IP_RANGE_START}-${IP_RANGE_END}" >&2
    exit 1
  fi
  if grep -qxF "$PINNED_IP" <<<"$USED_IPS"; then
    echo "Error: IP $PINNED_IP already in use" >&2
    exit 1
  fi
  IP="$PINNED_IP"
else
  IP=""
  for (( i=IP_RANGE_START; i<=IP_RANGE_END; i++ )); do
    cand="${IP_PREFIX}.$i"
    if ! grep -qxF "$cand" <<<"$USED_IPS"; then
      IP="$cand"
      break
    fi
  done
  if [[ -z "$IP" ]]; then
    echo "Error: no free IP in ${IP_PREFIX}.${IP_RANGE_START}-${IP_RANGE_END}" >&2
    exit 1
  fi
fi

# --- build lines ---
# dns-hosts.conf has a blanket local=/steenburg.net/ that makes dnsmasq
# authoritative for the whole zone, so we no longer emit a per-name local=.
NEW_DHCP="dhcp-host=${MAC},set:iot,${NAME},${IP},infinite"
NEW_ADDR="address=/${NAME}.steenburg.net/${IP}"

# --- dry run ---
if [[ $DRY_RUN -eq 1 ]]; then
  echo "DRY RUN — would append to $DHCP_HOSTS_FILE:"
  echo "  $NEW_DHCP"
  if [[ $NO_DNS -eq 0 ]]; then
    echo "and to $DNS_HOSTS_FILE:"
    echo "  $NEW_ADDR"
  fi
  exit 0
fi

# --- append ---
printf '%s\n' "$NEW_DHCP" >> "$DHCP_HOSTS_FILE"
if [[ $NO_DNS -eq 0 ]]; then
  printf '%s\n' "$NEW_ADDR" >> "$DNS_HOSTS_FILE"
fi

echo "Registered $NAME -> $MAC -> $IP. Commit dhcp-hosts.conf$([[ $NO_DNS -eq 0 ]] && echo ' + dns-hosts.conf') and sync to rpi-dns01 to take effect."
