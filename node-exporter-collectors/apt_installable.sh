#!/bin/bash
# apt_installable.sh — node_exporter textfile collector.
#
# Writes two gauges based on what `apt-get dist-upgrade -s` would actually
# install, which matches what a `apt full-upgrade` run would install.
#
# Context: the stock prometheus-node-exporter-collectors apt_info.py counts
# every package where python3-apt reports is_upgradable == True, which
# ignores dependency resolution, phased updates, and held-back packages —
# so a bookworm host sitting on security.debian.org can show dozens of
# "pending" upgrades that neither `apt upgrade` nor `apt full-upgrade`
# will actually install. The resulting number is not actionable.
#
# This script's number is: run full-upgrade now, this count goes to 0.

set -euo pipefail

OUT_DIR="${OUT_DIR:-/var/lib/prometheus/node-exporter}"
OUT_FILE="${OUT_DIR}/apt_installable.prom"
TMP_FILE="$(mktemp "${OUT_FILE}.XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT

total=0
security=0
if out=$(apt-get dist-upgrade -V -s -o Debug::NoLocking=true 2>/dev/null); then
    total=$(printf '%s\n' "$out" | grep -c '^Inst ' || true)
    security=$(printf '%s\n' "$out" | grep -E '^Inst .*-security' | wc -l || true)
fi

{
  echo "# HELP apt_upgrades_installable Apt packages that dist-upgrade would actually install."
  echo "# TYPE apt_upgrades_installable gauge"
  echo "apt_upgrades_installable ${total}"
  echo "# HELP apt_security_upgrades_installable Apt packages from a *-security pocket that dist-upgrade would actually install."
  echo "# TYPE apt_security_upgrades_installable gauge"
  echo "apt_security_upgrades_installable ${security}"
} > "$TMP_FILE"

chmod 0644 "$TMP_FILE"
mv "$TMP_FILE" "$OUT_FILE"
