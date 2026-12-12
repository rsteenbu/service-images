# Runbook: InternetDown

Fired when `max(probe_success{job="blackbox-icmp"}) == 0` for 2 min, i.e. ALL
blackbox ICMP targets (1.1.1.1 and 8.8.8.8) failed.

## First checks

1. `ping 1.1.1.1` from n100d — if this works, blackbox-exporter itself is
   broken. Restart it: `docker-compose -f ~/service-images/blackbox-exporter/docker-compose.yml restart`.
2. If ping fails too: `ping 192.168.1.1` (mikro-router) — is the LAN up?
3. If router reachable but internet is not: check router WAN state:
   `ssh admin@mikro-router '/ip dhcp-client print; /ip route print where dst-address=0.0.0.0/0'`.
4. If router unreachable: physical check — router power, modem, WAN cable.

## Cockpit

- Row 1 "Internet" tile flips to DOWN red.
- Row 4 WAN throughput goes flat.

## Remember

- This alert cannot reach your phone over your home wifi during an outage —
  that's what the Healthchecks.io heartbeat path is for. If the heartbeat
  alert fires simultaneously, both paths agree the uplink is out.
