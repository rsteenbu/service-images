# Runbook: LokiIngestionStopped

Fired when `rate(loki_distributor_lines_received_total[10m]) == 0` for 10 min —
Loki stopped receiving logs from Alloy.

## First checks

1. `docker ps | grep -E 'loki|alloy'` — both containers running?
2. `docker logs --since 10m loki_alloy_1 | tail -50` — Alloy pipeline errors?
3. `logcli query '{hostname="n100d"}' --since=5m --limit=3` — any logs
   coming through at all? If yes, Loki is fine and the alert is a false
   positive (edit the threshold).
4. `curl -sS http://localhost:3100/ready` — Loki healthy?

## Common causes

- Alloy pipeline config error after a reload — syntax error, missing stage.
  Check `loki/alloy-config.alloy` in git for recent changes.
- Alloy journal reader crashed; the `loki.source.journal` component in the
  config is finicky — see [[feedback_alloy_journal_relabeling]].
- Loki hit a storage limit or crashed OOM.

## Related

- [ServiceDown](./service-down.md) — if the `loki` scrape is also failing,
  the Loki container itself is down.
