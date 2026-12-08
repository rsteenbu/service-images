#!/usr/bin/env bash
# revoke-peer.sh — print mikro-router removal commands for a peer, archive
# the peer's 1Password item, and mark the ledger.
#
# Usage:
#   ./revoke-peer.sh <owner-device-user> [-y|--yes]
#
# Flow:
#   1. Looks up peer in ~/wg-keys/peers.json.
#   2. Prints RouterOS removal commands to stdout.
#   3. Waits for confirm (skipped with -y).
#   4. Archives the peer's 1Password item (recoverable for ~30 days).
#   5. Marks revoked=<today> in the ledger.
#   6. Removes any legacy local *.key / .conf files for the peer.
#
# Nothing is sent to the router.
#
# Related: RUNBOOK.md in this directory.

set -euo pipefail

KEYDIR="${WG_KEYDIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)}"
LEDGER="$KEYDIR/peers.json"

die() { printf 'revoke-peer: %s\n' "$*" >&2; exit 1; }

for cmd in op jq; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
[[ -r "$LEDGER" ]] || die "ledger not found: $LEDGER"
op whoami >/dev/null 2>&1 || die "op not signed in — run: op signin"

NAME=""
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    -*)       die "unknown flag: $arg" ;;
    *)        [[ -n "$NAME" ]] && die "too many positional args"; NAME="$arg" ;;
  esac
done
[[ -n "$NAME" ]] || die "usage: $0 <owner-device-user> [-y|--yes]"
[[ "$NAME" =~ ^[a-z0-9-]+$ ]] || die "name must be lowercase kebab: '$NAME'"

ENTRY=$(jq --arg n "$NAME" '.peers[] | select(.name == $n)' "$LEDGER")
[[ -n "$ENTRY" ]] || die "no ledger entry for '$NAME'"

OP_ITEM=$(jq -r '.op_item // empty' <<< "$ENTRY")
ALREADY_REVOKED=$(jq -r '.revoked // empty' <<< "$ENTRY")
TUN_IP=$(jq -r '.tunnel_ip // empty' <<< "$ENTRY")

if [[ -n "$ALREADY_REVOKED" ]]; then
  printf 'note: %s already marked revoked on %s in the ledger; proceeding to clean up any leftover state.\n' \
    "$NAME" "$ALREADY_REVOKED" >&2
fi

printf -- '--- mikro-router commands (stdout) ---\n' >&2
cat <<EOF
/interface/wireguard/peers/print where comment="${NAME}"
/interface/wireguard/peers/remove [find comment="${NAME}"]
/system/backup/save name=wg-peer-revoke-${NAME}-$(date +%Y%m%d)
EOF

{
  printf '\nPeer:            %s\n' "$NAME"
  printf 'Tunnel IP:       %s/32 (freed on revoke)\n' "${TUN_IP:-?}"
  printf '1P item:         %s\n' "${OP_ITEM:-<none>}"
} >&2

# Legacy local files (from pre-1P era)
mapfile -t LEGACY < <(
  cd "$KEYDIR"
  for f in "${NAME}-priv.key" "${NAME}-pub.key" "${NAME}-psk.key" "${NAME}.conf"; do
    [[ -e "$f" ]] && printf '%s\n' "$f"
  done
)
if (( ${#LEGACY[@]} > 0 )); then
  {
    printf 'Legacy local files to delete (%d):\n' "${#LEGACY[@]}"
    for f in "${LEGACY[@]}"; do printf '  %s/%s\n' "$KEYDIR" "$f"; done
  } >&2
fi

if [[ $ASSUME_YES -ne 1 ]]; then
  printf '\nRun the router commands above first, then confirm cleanup.\n' >&2
  printf 'Archive 1P item + mark revoked in ledger + delete legacy files? [y/N] ' >&2
  read -r answer
  case "$answer" in
    y|Y|yes|YES) ;;
    *) die "aborted — nothing changed" ;;
  esac
fi

# Archive 1P item (safer than permanent delete; recoverable ~30 days)
if [[ -n "$OP_ITEM" ]]; then
  if op item delete "$OP_ITEM" --archive >/dev/null 2>&1; then
    printf 'archived 1P item %s\n' "$OP_ITEM" >&2
  else
    printf 'WARNING: op item delete failed for %s — archive it manually.\n' "$OP_ITEM" >&2
  fi
fi

# Mark revoked in ledger (idempotent — preserve prior revoked date if set)
TODAY=$(date +%Y-%m-%d)
TMP_LEDGER=$(mktemp)
jq --arg n "$NAME" --arg date "$TODAY" \
  '(.peers[] | select(.name == $n) | .revoked) //= $date | (.peers[] | select(.name == $n) | .op_item) = null' \
  "$LEDGER" > "$TMP_LEDGER"
mv "$TMP_LEDGER" "$LEDGER"
printf 'ledger: %s marked revoked=%s\n' "$NAME" "$TODAY" >&2

# Legacy file cleanup
for f in "${LEGACY[@]}"; do
  rm -- "$KEYDIR/$f"
  printf 'deleted %s\n' "$f" >&2
done

printf '\nDone.\n' >&2
