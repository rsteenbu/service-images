# Runbook: AlloyLogParsingErrorRate

Fired when `loki_source_syslog_parsing_errors_total` grows at > 1 error/sec
for 10 min.

## First checks

1. Alloy UI: http://localhost:12345, find the `loki.source.syslog` component
   — it shows a sample of rejected lines.
2. Recent changes to any log producer? Example: a container started emitting
   a new log format, or a Mikrotik upgrade changed its syslog shape.
3. `docker logs --since 30m loki_alloy_1 | grep -i parse` for examples.

## Common causes

- A new or upgraded container is logging a format the Alloy pipeline's
  processors don't anticipate (e.g. multi-line stack traces).
- A new field appeared in nginx's JSON access log and a downstream pipeline
  stage expects a fixed schema.

## Fix

- Narrow: add a specific match stage in `alloy-config.alloy` for the new
  producer, with its own parser.
- Broader: accept the drop if the lines aren't important and the rate is
  bounded; raise the alert threshold.
