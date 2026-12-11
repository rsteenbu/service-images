# AlertmanagerCanary

## What it means

A startup-time self-test for the alerting pipeline. The rule fires for the first ~5 minutes after Alertmanager's process starts, resolves on its own, and proves end-to-end:

```
Prometheus (rule eval) → Alertmanager → Pushover → your phone
```

If you got the notification, the chain works. No action required.

## Expected behavior

- Fires within ~30s of `alertmanager` container start (one scrape + `group_wait: 30s`).
- Resolves ~5 min after start when `time() - process_start_time_seconds{job="alertmanager"} >= 300`.
- Because `send_resolved: true` is set on the receiver, Pushover gets both a firing and a resolved message per start.

## When it is *not* firing and you expected it to

You restarted Alertmanager but no notification arrived.

1. Is Prometheus scraping Alertmanager?
   ```
   curl -s 'http://localhost:9090/api/v1/targets?state=active' | jq '.data.activeTargets[] | select(.labels.job=="alertmanager")'
   ```
   Expect `health: "up"` and no `lastError`.

2. Did the rule evaluate?
   ```
   curl -s http://localhost:9090/api/v1/rules | jq '.data.groups[] | select(.name=="pipeline-canary")'
   ```
   Expect `state: "firing"` while Alertmanager is <5 min old.

3. Did Alertmanager accept the alert?
   ```
   curl -s http://localhost:9093/api/v2/alerts | jq
   ```

4. Did it try to notify?
   ```
   docker logs --tail 50 alertmanager_alertmanager_1 | grep -iE 'notify|pushover|dispatch'
   curl -s http://localhost:9093/metrics | grep 'pushover'
   ```
   `alertmanager_notifications_total{integration="pushover"}` must be increasing.

## Common failures

- **`permission denied` on `/run/secrets/pushover_*`** — Alertmanager runs as UID 65534. Host files must be world-readable (`chmod 644`); the parent `/home/rsteenbu/secrets/` is `700`, so no other user on n100d can reach them anyway.
- **`application token is invalid` from Pushover** — the secret file has a trailing newline. `wc -c` on each should be exactly **30**. Re-write with `printf '%s' '<value>' > file` (not `echo`).
- **Alert fires in Prometheus but never reaches Alertmanager** — check the `alerting:` block in `prometheus/prometheus.yml` and that `localhost:9093` is reachable from inside the Prometheus container (both run `network_mode: host`, so this is almost always a config issue, not a networking one).

## Related

- Rule: [`prometheus/rules/canary.yml`](../prometheus/rules/canary.yml)
- Receiver: [`alertmanager/alertmanager.yml`](../alertmanager/alertmanager.yml)
- Out-of-band dead-man path: Healthchecks.io watches the `healthchecks-heartbeat` sidecar in [`alertmanager/docker-compose.yml`](../alertmanager/docker-compose.yml); if the ping stops arriving, Healthchecks fires Pushover itself.
