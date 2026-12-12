# Runbook: AlloyConfigLoadFailure

Fired when `alloy_config_load_failures_total` increased in the last 15 min —
Alloy tried to reload its config and failed, so it's running whatever was
last valid.

## First checks

1. Most recent changes to `loki/alloy-config.alloy`? `git log -5 loki/alloy-config.alloy`.
2. `docker logs --since 15m loki_alloy_1 | grep -iE 'error|fail'` — the
   parse / validation error is usually on one line.
3. Visit Alloy's UI: http://localhost:12345 — it surfaces the error inline
   and highlights the broken component.

## Common causes

- Syntax error after an edit (missing `}`, trailing comma)
- Reference to a component that doesn't exist (typo)
- A `stage.match` placed after the stage it's trying to modify — Alloy
  pipelines evaluate top-down, see [[feedback_alloy_journal_relabeling]]

## Fix

- Correct the config.
- `docker exec loki_alloy_1 alloy run --reload /etc/alloy/config.alloy` or
  send SIGHUP to force reload; or just `docker-compose restart loki_alloy_1`.
