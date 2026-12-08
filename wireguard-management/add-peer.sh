#!/usr/bin/env bash
# add-peer.sh — mint a WireGuard peer, upload to 1Password, print router commands.
# No local copy of the private key survives the script.
#
# Usage: ./add-peer.sh <owner-device-user> [<ip-host-octet>]
#
# Example:
#   ./add-peer.sh jen-phone-user
#   ./add-peer.sh jen-phone-user 15
#
# Requires: op (signed in), jq, wg, qrencode.
# Ledger:   ~/wg-keys/peers.json (updated on success).
# Secrets:  staged under $(mktemp -d), scrubbed on exit unless upload fails.
#
# Related: RUNBOOK.md in this directory.

set -euo pipefail
umask 077

KEYDIR="${WG_KEYDIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)}"
LEDGER="$KEYDIR/peers.json"

die() { printf 'add-peer: %s\n' "$*" >&2; exit 1; }

for cmd in op jq wg qrencode; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
[[ -r "$LEDGER" ]] || die "ledger not found: $LEDGER"
op whoami >/dev/null 2>&1 || die "op not signed in — run: op signin  (or: op account add ...)"

[[ $# -ge 1 ]] || die "usage: $0 <owner-device-user> [<ip-host-octet>]"
NAME="$1"
IP_HOST="${2:-}"
[[ "$NAME" =~ ^[a-z0-9-]+$ ]] || die "name must be lowercase kebab: '$NAME'"

VAULT=$(jq -r '.op.vault' "$LEDGER")
ENDPOINT=$(jq -r '.server.endpoint' "$LEDGER")
DNS=$(jq -r '.server.dns' "$LEDGER")
TUN_PREFIX=$(jq -r '.server.tunnel_subnet | split("/")[0] | split(".") | .[0:3] | join(".")' "$LEDGER")
ALLOWED_IPS=$(jq -r '.server.allowed_ips | join(", ")' "$LEDGER")

# Refuse duplicate name even if revoked — audit trail preserved
if jq -e --arg n "$NAME" '.peers[] | select(.name == $n)' "$LEDGER" >/dev/null; then
  die "name '$NAME' already in ledger (including revoked entries); pick a different name"
fi

# Next-free IP from ledger (only non-revoked peers block an IP)
USED_IPS=$(jq -r '.peers[] | select(.revoked == null) | .tunnel_ip | split(".") | .[3]' "$LEDGER")
if [[ -z "$IP_HOST" ]]; then
  next=10
  while grep -qx "$next" <<< "$USED_IPS"; do next=$((next + 1)); done
  [[ $next -le 254 ]] || die "no free host octets in $TUN_PREFIX.0/24"
  IP_HOST="$next"
else
  [[ "$IP_HOST" =~ ^[0-9]+$ && $IP_HOST -ge 2 && $IP_HOST -le 254 ]] \
    || die "ip host octet out of range: $IP_HOST (want 2..254)"
  grep -qx "$IP_HOST" <<< "$USED_IPS" \
    && die "$TUN_PREFIX.$IP_HOST already allocated in ledger"
fi
TUN_IP="${TUN_PREFIX}.${IP_HOST}"

# Server public key (lives in peers.json under .server.public_key)
SERVER_PUB=$(jq -r '.server.public_key // ""' "$LEDGER")
if [[ -z "$SERVER_PUB" ]]; then
  {
    printf 'Server public key not set in %s.\n' "$LEDGER"
    printf 'On mikro-router: /interface/wireguard/print detail where name=wg-home\n'
    printf 'Paste the public-key= value: '
  } >&2
  read -r SERVER_PUB
  [[ -n "$SERVER_PUB" ]] || die "no server pub key given"
  TMP=$(mktemp)
  jq --arg pub "$SERVER_PUB" '.server.public_key = $pub' "$LEDGER" > "$TMP"
  mv "$TMP" "$LEDGER"
fi

# Staging — secrets live only in here, trap wipes on exit (unless retention set)
KEEP_STAGE=0
STAGE=$(mktemp -d --tmpdir "wg-stage-${NAME}-XXXXXX")
cleanup() {
  if [[ $KEEP_STAGE -eq 1 ]]; then
    {
      printf '\nWARNING: staging preserved at %s because an irreversible step failed.\n' "$STAGE"
      printf 'Finish the upload manually, then shred the dir:\n'
      printf '  shred -u %s/* && rmdir %s\n' "$STAGE" "$STAGE"
    } >&2
  else
    rm -rf "$STAGE"
  fi
}
trap cleanup EXIT

wg genkey > "$STAGE/priv"
wg pubkey < "$STAGE/priv" > "$STAGE/pub"
wg genpsk > "$STAGE/psk"
chmod 600 "$STAGE"/*
PRIV=$(cat "$STAGE/priv")
PUB=$(cat  "$STAGE/pub")
PSK=$(cat  "$STAGE/psk")

CONF="$STAGE/${NAME}.conf"
cat > "$CONF" <<EOF
[Interface]
PrivateKey = ${PRIV}
Address = ${TUN_IP}/32
DNS = ${DNS}

[Peer]
PublicKey = ${SERVER_PUB}
PresharedKey = ${PSK}
AllowedIPs = ${ALLOWED_IPS}
Endpoint = ${ENDPOINT}
PersistentKeepalive = 25
EOF
chmod 600 "$CONF"

{
  printf -- '\n--- Peer: %s @ %s/32 ---\n' "$NAME" "$TUN_IP"
  printf '\nStep 1. Paste these into mikro-router (also on stdout):\n\n'
} >&2

cat <<EOF
/interface/wireguard/peers/add interface=wg-home \\
  public-key="${PUB}" \\
  preshared-key="${PSK}" \\
  allowed-address=${TUN_IP}/32 \\
  comment="${NAME}"
EOF

{
  printf '\nStep 2. Save router config:\n'
  printf '  /system/backup/save name=wg-peer-add-%s-%s\n' "$NAME" "$(date +%Y%m%d)"
  printf '\nStep 3. Transfer the config to the device.\n'
  printf '  Phone/iPad (scan this QR with the WireGuard app):\n\n'
} >&2
qrencode -t ansiutf8 < "$CONF" >&2
{
  printf '\n  Laptop (scp from the laptop while on home Wi-Fi):\n'
  printf '    scp %s:%s ~/Downloads/\n' "$(hostname)" "$CONF"
  printf '    (this path is wiped when the script exits)\n'
  printf '\nStep 4. Verify the tunnel from the device (ping 192.168.1.1, dig home.steenburg.net).\n'
  printf '\nStep 5. When router update + device import + tunnel test all succeed, press\n'
  printf '        ENTER to upload the .conf to 1Password vault "%s" as a Secure Note,\n' "$VAULT"
  printf '        record the item id in the ledger, and wipe the staging dir.\n'
  printf '        Ctrl+C aborts — staging is still wiped, but nothing is in 1P or ledger.\n'
  printf '\n        If you abort AFTER running the router commands or importing on the device,\n'
  printf '        revoke there too or you have a dangling peer.\n'
  printf '\n> '
} >&2
read -r _

# Upload to 1Password
ITEM_JSON=$(op item create \
  --category "Secure Note" \
  --vault "$VAULT" \
  --title "$NAME" \
  --tags "wireguard,home,peer" \
  "notesPlain=$(cat "$CONF")" \
  --format json) || { KEEP_STAGE=1; die "op item create failed"; }

OP_ITEM_ID=$(jq -r '.id' <<< "$ITEM_JSON")
[[ -n "$OP_ITEM_ID" && "$OP_ITEM_ID" != "null" ]] || { KEEP_STAGE=1; die "couldn't extract op item id"; }

# Append to ledger atomically
TODAY=$(date +%Y-%m-%d)
TMP_LEDGER=$(mktemp)
jq --arg n "$NAME" --arg ip "$TUN_IP" --arg date "$TODAY" --arg item "$OP_ITEM_ID" \
  '.peers += [{"name": $n, "tunnel_ip": $ip, "device": null, "provisioned": $date, "revoked": null, "op_item": $item}]' \
  "$LEDGER" > "$TMP_LEDGER" || { KEEP_STAGE=1; die "ledger jq transform failed"; }
mv "$TMP_LEDGER" "$LEDGER" || { KEEP_STAGE=1; die "ledger mv failed"; }

{
  printf '\nUploaded to 1Password:  item id %s  (vault %s)\n' "$OP_ITEM_ID" "$VAULT"
  printf 'Ledger appended:        %s\n' "$LEDGER"
  printf 'Staging dir wiped on exit.\n'
  printf '\nTo view this peer later: op item get %s\n' "$OP_ITEM_ID"
} >&2
