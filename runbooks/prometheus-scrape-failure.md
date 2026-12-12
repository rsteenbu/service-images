# Runbook: PrometheusScrapeFailure

Catch-all: any scrape target with `up == 0` for 10 min. The narrower rules
(HostDown, ServiceDown, InternetDown) usually fire first — if only this one
is firing, it's for a job that doesn't have its own dedicated alert yet.

## First checks

1. The firing alert's `instance` label names the target. Visit Prometheus
   targets page: http://localhost:9090/targets — find the target, read the
   scrape error.
2. Common patterns:
   - `connection refused` → container not running
   - `context deadline exceeded` → slow scrape or network issue
   - `404` / `403` → endpoint moved or auth broken

## Add a dedicated rule?

If this scrape failure is important enough to need its own severity/wording,
promote the target to the appropriate rule file (critical.yml / warning.yml)
with a specific alert name and runbook.
