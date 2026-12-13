# dnsmasq (rpi-dns01)

Authoritative split-DNS + DHCP for the home network. Runs on `rpi-dns01`
(192.168.1.5) as a docker-compose project with an `autoheal` sidecar.
Serves VLAN 10 (home), 30 (iot), 40 (kids) and 50 (guest); each VLAN sees
rpi-dns01 as `.5`.

Depended on by:
- All DHCP clients on those four VLANs.
- Internal LAN clients resolving `*.steenburg.net` to `192.168.1.12`
  (split-DNS; avoids hairpin NAT and keeps Authelia's internal-IP check
  working — see root CLAUDE.md "Auth" section).
- `mikro-router` resolving internal names for its nightly SFTP config
  backup — `/ip dns servers=192.168.1.5`. See `[[mikrotik-peer-dns]]`.
- WireGuard peers — `wireguard-management/peers.json` hard-codes
  `dns: 192.168.1.5`, and peers route to it through the tunnel.
  **If this IP ever moves, all peer configs have to be reissued.**

## Files at a glance

| File | What it is |
| --- | --- |
| `dnsmasq.conf` | Main config; binds the four VLAN interfaces, upstream = 1.1.1.1 (`no-resolv` + `server=`), `conf-file=` includes the two files below |
| `dns-hosts.conf` | **DNS records.** Split-horizon `address=` + `local=` pairs for `*.steenburg.net`, and `host-record=` entries for static-IP infrastructure (routers, servers) |
| `dhcp-hosts.conf` | **DHCP reservations.** `dhcp-host=` lines; the hostname field doubles as a bare-name A record, so one line = reservation + DNS |
| `docker-compose.yml` | dnsmasq (host-network, `autoheal=true` label) + `willfarrell/autoheal` sidecar that restarts it if the healthcheck flips to `unhealthy` |
| `register-device.sh` | IoT onboarding helper — see `README-register-device.md` |
| `interfaces`, `modules`, `setup/rpi-dns01-vlans.sh` | Host-side networking artifacts (see "Replacing the host" below) |

## Adding a new split-horizon service name (`foo.steenburg.net`)

Internal clients hit nginx on `192.168.1.12`; external clients hit the
public IP via a CNAME chain. Both halves must be set or you'll see the
"A and CNAME both returned" issue (invalid per RFC 1912 — different
clients behave differently).

### External (public DNS)

In Route53 zone `steenburg.net`, add:

```
foo.steenburg.net.   CNAME   home.steenburg.net.
```

`home.steenburg.net` is the dynamic-A record kept in sync with the ISP
IP by `route53/update.sh`.

### Internal (this repo)

Append to `dns-hosts.conf`:

```
address=/foo.steenburg.net/192.168.1.12
local=/foo.steenburg.net/
```

**Both lines matter.** `address=/.../` only answers A queries; dnsmasq
still forwards CNAME/AAAA/etc. upstream, where clients follow the
external chain back out of the LAN. `local=/.../` tells dnsmasq "I am
authoritative for this name, don't forward anything" — other query
types return NXDOMAIN and the A wins cleanly. Omitting `local=/.../` is
what caused the `budget.steenburg.net` leak to the public IP from Mac
clients.

## Onboarding a new IoT device

Use `register-device.sh` — it writes the DHCP reservation and
(by default) the split-DNS record in one shot. See
`README-register-device.md` for the full flow.

## Adding a static-IP infrastructure host

Append a bare `host-record=` to `dns-hosts.conf`:

```
host-record=myhost,myhost.steenburg.net,192.168.1.42
```

If it's going to DHCP, add a reservation to `dhcp-hosts.conf` instead —
the hostname becomes a DNS record automatically.

## Deploy

rpi-dns01 has its own clone of this repo at `~/service-images`. Deploy
is commit → push → pull → restart. dnsmasq has to be restarted (not
SIGHUP'd) to pick up changes in `conf-file=` includes — SIGHUP only
covers `dhcp-hostsfile=` / `addn-hosts=`, which we don't use.

```sh
# from this directory on n100d, after committing:
git push origin main
ssh rpi-dns01 'cd ~/service-images && git pull && cd dnsmasq && sudo docker-compose restart dnsmasq'
```

Commit first so both hosts stay on the same baseline — any ad-hoc edit
on rpi-dns01 would conflict with the next pull.

## Verify

```sh
# internal: one A record, no CNAME chain
dig +noall +answer foo.steenburg.net @rpi-dns01

# external: CNAME chain ending in the public A
dig +noall +answer foo.steenburg.net @1.1.1.1

# through a client resolver: internal A only
host foo.steenburg.net
```

If `host` prints both an A record and a CNAME, the `local=/.../` line
is missing or dnsmasq wasn't restarted.

## Replacing the host

Current action: swap rpi-dns01 for an rpi5 + SSD (previously built for
WG, repurposed now that WG lives on `mikro-router`).

**Hard requirements for the replacement:**

- IP **192.168.1.5** must be preserved. WG peer configs and
  `mikro-router`'s `/ip dns servers` hard-code it. Moving it means
  reissuing every WG peer config and editing the router.
- Hostname **`rpi-dns01`** should stay — `dns-hosts.conf` has a
  `host-record=rpi-dns01,...` entry and the convention is baked into
  CLAUDE.md, memories, and runbooks.
- The box binds to tagged VLAN interfaces (eth0.10/30/40/50), so the
  switch port needs to pass those tags. VLAN 20 is **not** used on
  rpi-dns01 (removed 2026-12-11; APs moved to admin VLAN via the
  Mikrotik, not here).

**Bootstrap on the new host:**

1. Burn Pi OS Lite (or Debian for Pi 5) to the SSD, boot, set hostname
   `rpi-dns01`, enable ssh, add the operator's key.
2. Install prerequisites:
   ```
   sudo apt update
   sudo apt install -y docker.io docker-compose
   ```
3. Bring up the tagged VLAN interfaces.
   - If the image uses NetworkManager (Pi OS Bookworm default), run
     `setup/rpi-dns01-vlans.sh` after editing it to drop VLAN 20
     (admin) — not used on this host.
   - If the image uses ifupdown, copy `interfaces` to
     `/etc/network/interfaces` and enable the `8021q` module per the
     `modules` file; `ifup -a`.
4. Pin the host at `192.168.1.5` on the home VLAN.
5. Clone this repo to `/home/rsteenbu/service-images`, then:
   ```
   cd /home/rsteenbu/service-images/dnsmasq
   sudo docker-compose up -d
   ```
6. Apply the Pi appliance maintenance pattern (unattended-upgrades for
   `*-security`, auto-reboot at 04:00, Alloy log shipping). See the
   `pi-appliance-maintenance` memory for the exact drop-ins.

**Cutover:**

- Keep the old rpi-dns01 running on a different IP until the new one
  is answering. Validate with the `dig` commands above.
- Then shut the old one down and move 192.168.1.5 to the new host.
- Watch `mikro-router`'s SFTP backup and a WG peer end-to-end — those
  are the two paths that will break silently if DNS is wrong.

## Maintenance

- `autoheal` sidecar restarts dnsmasq when its healthcheck (an internal
  `home.steenburg.net` lookup) flips `unhealthy`. Don't strip either
  half: the healthcheck detects upstream deadlock, the sidecar
  recovers. Added after the 2026-11-10 outage where dnsmasq stayed
  hung ~13 min.
- DHCP leases live in `dnsmasq.leases/` on rpi-dns01 only — not synced
  back here. Inspect with `ssh rpi-dns01 sudo cat /home/rsteenbu/service-images/dnsmasq/dnsmasq.leases/dnsmasq.leases`.
- Logs ship to Loki via the Docker `syslog` driver → `n100d:1514`.
  dnsmasq's severity is forced to `info` in `loki/alloy-config.alloy`
  (otherwise the Docker driver tags everything as `error`).
