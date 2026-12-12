# Runbook: ServiceDown

Fired when `up{job=~"nginx|home-assistant|loki|alertmanager|mikrotik-backup-freshness"} == 0` for 5 min.

## First checks

1. `docker ps | grep <service>` — container running?
2. If not: `docker-compose -f ~/service-images/<service>/docker-compose.yml up -d`.
3. If running: `docker logs --since 10m <container>` — look for crash loop,
   config error, upstream dependency.
4. Nginx specifically: `bash ~/service-images/nginx/reload-nginx-docker.sh`
   if a cert renewal or config change didn't reload cleanly.

## Common causes

- Config file edit without reload (e.g. `prometheus.yml` after Edit tool rename
  — bind-mount inode cache; `docker-compose restart` fixes)
- Upstream dependency down (home-assistant can't reach n100d DB, etc.)
- Disk full on `/ext/prometheus/data` (checked by HighDiskUsage alert — if
  not firing yet, check `df -h /ext/prometheus/data`)

## Related

- [HostDown](./host-down.md) — if the whole host is down, service-down is downstream.
