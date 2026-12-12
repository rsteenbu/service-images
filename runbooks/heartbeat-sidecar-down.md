# Runbook: HeartbeatSidecarDown

Fires when `rate(heartbeat_pings_total[15m]) == 0` for 10 min. The
healthchecks-heartbeat sidecar either isn't running, is stuck, or its
logs aren't reaching Alloy. This is the **out-of-band** paging path —
if n100d goes dark and this is already broken, you won't get paged
when the house router dies either.

## First checks

1. Is the container up?
   `docker ps --filter name=healthchecks-heartbeat`
2. Recent lines from it:
   `docker logs --since 20m alertmanager_healthchecks-heartbeat_1`
   Expect one `heartbeat ping ok` every 5 min.
3. Alloy still seeing the lines?
   `curl -sG --data-urlencode 'query=sum(count_over_time({application="healthchecks-heartbeat"}[20m]))' http://localhost:3100/loki/api/v1/query`
4. Counter is actually being incremented on the Alloy side?
   `curl -sG --data-urlencode 'query=rate(loki_process_custom_heartbeat_pings_total[15m])' http://localhost:9090/api/v1/query`
   (Alloy's `stage.metrics` prefixes counter names with `loki_process_custom_`.)

## Common causes

- Sidecar container restarted and failed to come back (ping-url secret
  missing, wrong path). Check `docker logs` tail for curl errors.
- Alloy `loki.process "syslog"` pipeline was edited and the
  `stage.match` block for `application="healthchecks-heartbeat"` was
  reordered or removed. See the companion stage in
  `loki/alloy-config.alloy`.
- Loki is down and the log pipeline can't deliver — but LokiIngestionStopped
  (critical) should fire first.

## Fix

- Restart the sidecar:
  `cd alertmanager && docker-compose up -d healthchecks-heartbeat`
- If Alloy config is off, correct it and restart:
  `cd loki && docker-compose restart alloy`
- Confirm a ping reaches Healthchecks.io from outside: the dashboard
  at [healthchecks.io](https://healthchecks.io) also shows last ping
  time per check, and will send its own "down" email if ours is wrong.
