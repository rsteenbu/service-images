# Home Assistant on n100d — design notes

Status: **not started**. Captured 2026-11-29 to preserve context.

Trigger: picked up a couple of ESPHome WiFi smart plugs. Want HA + ESPHome
dashboard running on n100d in the usual docker-compose style.

## Goal

Run Home Assistant (Container) and the ESPHome dashboard on n100d, control
ESPHome smart plugs that live on the IoT WiFi (VLAN 30), without flattening
the VLAN segmentation.

## Network architecture — the key decision

Initial assumption was that n100d / the HA container needed to be on VLAN 30
alongside the plugs. **That's not required.**

ESPHome's native API is plain TCP on port 6053 — fully routable across
VLANs. The only thing that doesn't cross L3 boundaries is mDNS
auto-discovery, and that's solvable other ways (manual add by IP, dnsmasq
reservation, or an mDNS reflector on the router).

### Options considered

**A. Keep HA on VLAN 10, open one cross-VLAN firewall hole (recommended)**
  - HA container on n100d, same L2 segment as everything else.
  - Plugs get static DHCP leases in `dnsmasq/` so they have stable IPs.
  - Add plugs to HA by IP (skip discovery entirely).
  - Mikrotik firewall rule: VLAN 10 → VLAN 30 allow TCP 6053 (and 80 if we
    want the ESPHome per-device web UI).
  - Default IoT→home block stays in place.
  - Minimal blast radius. Fits the current infra pattern.

**B. Dual-home n100d onto VLAN 30**
  - Extension of [[project_n100d_vlan_migration]] (currently deferred, was
    planned for VLAN 20).
  - Would also solve mDNS, but it's a lot of host-level change for two
    smart plugs.
  - Revisit only if IoT device count grows significantly or we need
    broadcast-based protocols (SSDP, etc.).

**C. Docker macvlan interface on VLAN 30 for the HA container**
  - HA gets its own IP on VLAN 30 without touching the host.
  - Problem: host↔macvlan traffic is blocked by default, so HA talking
    back to nginx / Prometheus / Authelia on VLAN 10 becomes awkward
    (needs a second interface or a workaround interface on the host).
  - Rejected for this use case.

**D. mDNS reflector on Mikrotik**
  - Would make auto-discovery work across VLANs.
  - Nice-to-have, not needed if we're adding devices by IP. Defer.

**Decision**: go with **Option A** when we start.

## Native API vs MQTT

For two plugs, **native API** wins:
  - One firewall hole, HA ↔ device direct.
  - No extra broker to run.

Revisit MQTT (add a `mosquitto/` compose dir) only if we want non-HA
consumers to subscribe to device state, or if device count grows past the
point where native-API connection management is a pain.

## Compose service shape (sketch)

Directory: `HomeAssistant/` (this one).

Planned files:
  - `docker-compose.yml` — HA + optional ESPHome dashboard
  - `config/` — bind-mounted HA config dir (git-ignored except
    `configuration.yaml` skeleton)
  - `esphome/` — bind-mounted ESPHome config dir

Container-level considerations:
  - `network_mode: host` is NOT needed if we skip local-net discovery.
    Use default bridge; proxy through nginx like Grafana.
  - If we ever want HomeKit integration from HA itself, revisit — HomeKit
    needs host mode (or a working mDNS story).
  - `TZ=America/New_York` (match other services).
  - Syslog logging driver to `udp://n100d:514` — copy the `logging:` block
    from an existing compose file.

## Auth / external access

Follow the Grafana / Mainsail pattern:
  - New nginx vhost in `nginx/sites-enabled/` for `ha.steenburg.net`
    (or `home-assistant.steenburg.net`).
  - Internal clients (192.168.0.0/16) bypass Authelia via the existing
    snippet.
  - External clients hit Authelia one_factor.
  - In HA's `configuration.yaml` `http:` block, set:
    - `use_x_forwarded_for: true`
    - `trusted_proxies:` with the nginx container's IP
  - Split-DNS: add A record for `ha.steenburg.net` → `192.168.1.12` in
    `dnsmasq/` and sync to rpi-dns01.

## Logging / observability

  - Syslog driver covers HA logs → Loki.
  - Enable HA's built-in **Prometheus** integration — scrape target goes
    into `prometheus/` config. Free dashboard panels.
  - No Grafana dashboard provisioning yet; add later under
    `grafana/provisioning/dashboards/` if useful.

## Homebridge coexistence

Already running `homebridge/` on n100d. Pre-decide before building:

  - **Option 1**: HA becomes the primary; use HA's HomeKit Bridge
    integration; eventually retire Homebridge.
  - **Option 2**: Keep Homebridge for existing HomeKit stuff, HA for the
    new ESPHome devices. Both coexist indefinitely.

Leaning Option 1 long-term, but no need to decide at kickoff.

## DHCP / DNS for the plugs

In `dnsmasq/`:
  - Add static DHCP reservations for each plug (MAC → IP in the VLAN 30
    range).
  - Optional: add short DNS A records (`plug-livingroom.steenburg.net` →
    reserved IP). Only do this if we're confident the reservation sticks;
    otherwise skip to avoid stale-alias pattern (see 2cbdc7a / lutron
    revert in CLAUDE.md).

Commit + sync to rpi-dns01. Plugs will need to be flashed with ESPHome
configs that join the IoT SSID (whichever CAPsMAN SSID maps to VLAN 30).

## Firewall rule (Mikrotik)

On `mikro-router`, add to the forward chain:

```
/ip firewall filter
add chain=forward action=accept \
    src-address=<n100d IP on VLAN 10> \
    dst-address=<VLAN 30 subnet> \
    protocol=tcp dst-port=6053 \
    comment="HA → ESPHome native API"
```

Place above the existing VLAN 10 → VLAN 30 block rule. Verify rule order
after adding. Note: the plug-to-HA return traffic should be covered by
existing established/related rules — confirm when implementing.

## ESPHome firmware workflow

  - Flash plugs via USB-serial once (initial provisioning).
  - After that, OTA via the ESPHome dashboard (which needs to reach the
    plug on port 6053 and ~80 — same firewall rule covers it).
  - Store each plug's `.yaml` under `HomeAssistant/esphome/` — commit it
    to the repo (no secrets; use `!secret` for the WiFi password and keep
    `secrets.yaml` out of git).

## Open questions for future-me

  - Which SSID / CAPsMAN config actually maps to VLAN 30? Confirm before
    flashing plugs.
  - Do we want the ESPHome dashboard exposed externally via Authelia, or
    internal-only? (Default: internal-only.)
  - Is there a Zigbee/Z-Wave future? If yes, decide now whether to buy a
    USB radio and pass it through — would need `devices:` mapping with
    `/dev/serial/by-id/...` for stability.
  - Long-term Homebridge → HA migration plan.

## Related memory

  - [[project_n100d_vlan_migration]] — dual-homing plan, currently paused.
  - [[project_mikrotik_network]] — VLAN map.
  - [[feedback_mikrotik_forward_chain_vs_same_subnet]] — forward chain
    only sees inter-VLAN traffic (relevant for the firewall rule above).
  - [[project_dmz_migration]] — downstream, HA stays internal.
