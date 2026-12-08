#!/usr/bin/env bash
# migrate-to-1p.sh — one-time migration of locally-held WG peer configs into 1Password.
# Idempotent: skips peers whose ledger entry already has op_item set.
# Does NOT touch mikro-router; secrets already in use stay valid.
#
# Usage: ./migrate-to-1p.sh [-y|--yes]
#
# For each pending peer:
#   1. Create a Secure Note in the 1P vault (vault from ledger .op.vault).
#   2. Record the item id in peers.json under that peer's op_item.
#   3. Delete the four local files (<name>-{priv,pub,psk}.key and .conf).
#
# After this run, local files should contain only: peers.json, RUNBOOK.md,
# and the three scripts.
#
# Related: RUNBOOK.md in this directory.

set -euo pipefail

KEYDIR="${WG_KEYDIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)}"
LEDGER="$KEYDIR/peers.json"

die() { printf 'migrate: %s\n' "$*" >&2; exit 1; }

for cmd in op jq; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
[[ -r "$LEDGER" ]] || die "ledger not found: $LEDGER"
op whoami >/dev/null 2>&1 || die "op not signed in — run: op signin"

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    *)        die "unknown arg: $arg" ;;
  esac
done

VAULT=$(jq -r '.op.vault' "$LEDGER")

if ! op vault get "$VAULT" >/dev/null 2>&1; then
  printf 'creating 1P vault: %s\n' "$VAULT" >&2
  op vault create "$VAULT" >/dev/null
fi

mapfile -t PENDING < <(
  jq -r '.peers[] | select(.revoked == null and (.op_item == null or .op_item == "")) | .name' "$LEDGER"
)

if (( ${#PENDING[@]} == 0 )); then
  printf 'nothing pending — all active peers already in 1Password.\n' >&2
  exit 0
fi

{
  printf 'Peers to migrate into 1P vault "%s" (%d):\n' "$VAULT" "${#PENDING[@]}"
  for n in "${PENDING[@]}"; do printf '  %s\n' "$n"; done
  printf '\nFor each: upload %s/<name>.conf as a Secure Note (title=<name>),\n' "$KEYDIR"
  printf 'record the item id in the ledger, then delete the four local files.\n'
} >&2

if [[ $ASSUME_YES -ne 1 ]]; then
  printf '\nProceed? [y/N] ' >&2
  read -r answer
  case "$answer" in y|Y|yes|YES) ;; *) die "aborted — nothing changed" ;; esac
fi

for NAME in "${PENDING[@]}"; do
  CONF="$KEYDIR/${NAME}.conf"
  if [[ ! -r "$CONF" ]]; then
    printf 'skip %s: %s not readable (already cleaned?)\n' "$NAME" "$CONF" >&2
    continue
  fi

  ITEM_JSON=$(op item create \
    --category "Secure Note" \
    --vault "$VAULT" \
    --title "$NAME" \
    --tags "wireguard,home,peer" \
    "notesPlain=$(cat "$CONF")" \
    --format json)

  OP_ID=$(jq -r '.id' <<< "$ITEM_JSON")
  [[ -n "$OP_ID" && "$OP_ID" != "null" ]] || die "no item id returned for $NAME"

  TMP=$(mktemp)
  jq --arg n "$NAME" --arg id "$OP_ID" \
    '(.peers[] | select(.name == $n) | .op_item) = $id' \
    "$LEDGER" > "$TMP"
  mv "$TMP" "$LEDGER"

  for f in "${NAME}-priv.key" "${NAME}-pub.key" "${NAME}-psk.key" "${NAME}.conf"; do
    [[ -e "$KEYDIR/$f" ]] && rm -- "$KEYDIR/$f"
  done

  printf 'migrated %s → op item %s; local files deleted.\n' "$NAME" "$OP_ID" >&2
done

printf '\nDone. %d peer(s) migrated.\n' "${#PENDING[@]}" >&2
