# Home Assistant on n100d — design notes

Status: **HA core deployed** (2026-11-29) — compose project up, nginx vhost
live at `https://ha.steenburg.net/`, split-DNS wired, onboarding works.
Still deferred: ESPHome dashboard, VLAN-30 firewall rule, Prometheus scrape,
Grafana dashboard, Homebridge → HA migration.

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

## Plug sourcing — adding more devices later

As of 2026-12-07, Athom US V2 is often out of stock and **Kauf PLF10 is
sold out across vendors**. Fallback options, in order of fit:

**Preflashed with ESPHome (preferred — matches current pattern)**
  - **Athom US V2** — restocks faster than Kauf; check Athom's own store
    as well as AliExpress.
  - **LocalBytes** (UK) — ships with Tasmota by default; request ESPHome
    at checkout or OTA-flash Tasmota → ESPHome. Pricier, slower shipping
    to US. Confirm ESPHome option is still offered at order time.

**Non-ESPHome but clean HA integration**
  - **More Shelly Gen 3/4** — in stock at Amazon, same Shelly integration
    we're already setting up, same firewall rule. Lowest friction when
    ESPHome plugs are unavailable.

**Flashable yourself (only if we want to tinker)**
  - **Sonoff S31** — the classic ESP8266 plug, header pins under the
    sticker. One-time serial flash per device. Hard to find on Amazon at
    the moment; check Itead directly or AliExpress.

**Matter-over-WiFi (viable alternative — new category)**
  - **Sonoff S41 Matter / S60 Matter / S61 Matter** and other Matter-
    certified WiFi plugs work with HA natively via the Matter protocol —
    no ESPHome, no cloud. Model name must include "Matter" / "-M";
    non-Matter variants of the same part number exist, so verify the SKU.
  - Requires running **`python-matter-server`** as a separate compose
    service alongside HA. Adds one more container to this stack.
  - **Commissioning needs mDNS/BLE reachability** between HA Matter
    server and plug. mDNS doesn't cross VLANs by default; see the
    "Network architecture" section — if we go Matter, commissioning
    becomes an argument for an mDNS reflector on `mikro-router`, or
    briefly commissioning on VLAN 10 and moving the plug to VLAN 30
    after.
  - Firewall rule for routed Matter traffic: **TCP 5540** (Matter default
    port) from HA → VLAN 30, in addition to or instead of 6053/80.
  - Matter prefers **IPv6**; confirm IPv6 is enabled on VLAN 30 (or that
    IPv4 fallback works reliably) before committing.

**Avoid / verify-before-buying**
  - **Non-Matter newer Sonoff S-series** (plain S40 Lite, S41, S60, S61
    without the Matter suffix) — these run eWeLink stock firmware on
    Realtek/Beken chips. Options are OpenBeken (separate firmware
    ecosystem) or SonoffLAN integration (local, but one more HA
    integration to maintain). Neither is great; prefer the Matter variant
    if going Sonoff, or pick a different brand.
  - **Generic "Tuya / Smart Life" plugs on Amazon** — many used to be
    ESP-based but have silently revved to Realtek/Beken. Brand name is
    not sufficient; find a teardown or community thread for the specific
    model + revision before ordering. A "Matter" sticker on the box is a
    cleaner shortcut than a chip teardown.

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

Directory: `home-assistant/` (this one).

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

**Implemented: LAN-only** (diverged from the initial "Authelia for external"
plan). HA controls the whole house — treating it like homebridge/ntop is
safer than exposing it through Authelia, and HA's own auth with MFA is
strong enough for internal clients. If remote access ever becomes a need,
revisit via VPN or Nabu Casa rather than opening the nginx vhost to the
public internet.

Shape (in-tree):
  - `nginx/sites-enabled/ha` — `server_name ha.steenburg.net`, `allow
    192.168.0.0/16; deny all;` at server scope, no Authelia snippet.
  - WebSocket proxying on (`Upgrade` / `Connection: Upgrade`) — the HA UI,
    companion app, and live-log streams all need it.
  - `client_max_body_size 100M` for backups / media uploads.
  - HA's bridge subnet pinned to `172.25.0.0/24` in `docker-compose.yml`
    so the proxy-source address (gateway `.1`) is stable across container
    recreates.
  - HA sees proxied requests from `172.25.0.1`; that IP + `127.0.0.1` +
    `::1` are the `trusted_proxies`, with `use_x_forwarded_for: true`.
  - Split-DNS: `ha.steenburg.net` → `192.168.1.12` lives in
    `dnsmasq/dns-hosts.conf` alongside the other service aliases.

### HTTP config storage behavior (HA 2025.x) — gotcha

HA moved `http:` integration config to `.storage/http`. The yaml block in
`configuration.yaml` is **only read on the first startup** (controlled by
`yaml_migration_done` in that storage file); yaml edits after that are
silently ignored. The symptom is an `ERROR [homeassistant.components.http
.forwarded] A request from a reverse proxy was received from <IP>, but
your HTTP integration is not set-up for reverse proxies` on every request,
with HA returning `400 Bad Request` to clients that send `X-Forwarded-For`
(which, in this setup, is every request through nginx).

The yaml in `configuration.yaml` is kept as documentation of intent and as
the bootstrap source if `.storage/http` is ever deleted. For ongoing
changes, in order of cleanliness:

  1. Edit via the UI under Settings → System → Network → Trusted Proxies.
  2. Edit `.storage/http` directly (patch the `data.stable` object) and
     restart HA.
  3. Edit `configuration.yaml`, flip `yaml_migration_done` to `false` in
     `.storage/http`, restart HA. HA re-reads yaml into `data.pending`
     (runtime respects pending), and on the next restart `pending`
     promotes to `stable`. Script the promotion if needed.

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
