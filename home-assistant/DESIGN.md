# Home Assistant on n100d — design notes

Status: **not started**. Captured 2026-11-29 to preserve context.

Trigger: picked up a couple of WiFi smart plugs. Want HA + ESPHome dashboard
running on n100d in the usual docker-compose style.

## Goal

Run Home Assistant (Container) and the ESPHome dashboard on n100d, control
WiFi smart plugs that live on the IoT WiFi (VLAN 30), without flattening the
VLAN segmentation.

## Device inventory

1. **Athom US V2 Plug** — preflashed with ESPHome. Talks to HA via
   ESPHome's **native API** on **TCP 6053**. Managed from the ESPHome
   dashboard (OTA updates, YAML config edits).
2. **Shelly Smart Plug US Gen 4** — runs stock Shelly OS (not ESPHome).
   Gen 4 is RPC-based (HTTP + WebSocket on **TCP 80**). HA talks to it via
   the built-in **Shelly** integration, which handles Gen 2+ RPC devices
   natively. Shelly also supports MQTT as an alternative transport.

Both are WiFi-only, both go on VLAN 30. They use two different HA
integrations but both are built in — no HACS/custom components needed.

### Re-flash the Shelly with ESPHome?

Technically possible (ESP32-based), but loses the power-monitoring
calibration that Shelly ships with and the Shelly cloud/BLE features.
Not worth it unless we're consolidating everything onto one protocol.
Default: keep stock firmware.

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

## Transport: native integrations vs MQTT

For this small device count, **use each device's native HA integration**:
  - Athom plug → ESPHome native API (TCP 6053).
  - Shelly plug → Shelly RPC (TCP 80).
  - No broker to run; two integrations but both are built in.

Revisit **MQTT** (add a `mosquitto/` compose dir) only if:
  - We want non-HA consumers subscribing to device state, OR
  - Device count grows to the point where a broker simplifies things, OR
  - We want a single transport across ESPHome + Shelly (both support
    publishing to MQTT).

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

## Firewall rules (Mikrotik)

On `mikro-router`, add to the forward chain. Two ports needed:
  - **6053/tcp** — ESPHome native API (Athom plug).
  - **80/tcp** — Shelly RPC, and also ESPHome dashboard OTA / web UI.

```
/ip firewall filter
add chain=forward action=accept \
    src-address=<n100d IP on VLAN 10> \
    dst-address=<VLAN 30 subnet> \
    protocol=tcp dst-port=6053,80 \
    comment="HA → smart plugs (ESPHome API + Shelly RPC)"
```

Place above the existing VLAN 10 → VLAN 30 block rule. Verify rule order
after adding. Note: plug-to-HA return traffic should be covered by
existing established/related rules — confirm when implementing.

## Device provisioning workflow

### Athom plug (ESPHome)

  - Comes preflashed with Athom's stock ESPHome firmware. First connect
    via the AP it broadcasts on power-up (or follow Athom's docs) to join
    the IoT SSID.
  - Pull its stock YAML via the ESPHome dashboard "Adopt" flow, then move
    the config under `home-assistant/esphome/` and commit.
  - After that, OTA via the ESPHome dashboard.
  - Use `!secret wifi_password` etc.; keep `secrets.yaml` out of git.

### Shelly plug (stock firmware)

  - Power up, join its default AP (`ShellyPlusPlugUS-<mac>` or similar),
    configure WiFi to the IoT SSID via the local web UI.
  - Set a device password (Shelly RPC supports digest auth — HA's Shelly
    integration will prompt for it).
  - Disable Shelly Cloud if we want to keep the device off the internet
    (optional; firewall on VLAN 30 would block it outbound anyway if
    egress is restricted — check IoT VLAN egress policy when setting up).
  - No repo-side config file — Shelly settings live on the device.
    Document any non-default settings in this directory as a plain
    `shelly-notes.md` when we build this out.

## Open questions for future-me

  - Which SSID / CAPsMAN config actually maps to VLAN 30? Confirm before
    joining plugs.
  - IoT VLAN egress policy — do we currently block VLAN 30 → internet?
    Affects whether we need to actively disable Shelly Cloud, and whether
    Athom/Shelly OTA update checks can reach their vendors (not needed if
    we only OTA locally).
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
