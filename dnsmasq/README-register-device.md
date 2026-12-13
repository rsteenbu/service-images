# register-device.sh

Single-command IoT device onboarding for the home dnsmasq setup. Appends a static DHCP reservation to `dhcp-hosts.conf` and (by default) a split-DNS A record to `dns-hosts.conf`. The operator reviews, commits, and syncs to rpi-dns01 through the usual flow.

## Scope

Fully automates: DHCP reservation, hostname pin, split-DNS A record on the home VLAN.

Explicitly does **not**: commit to git, push, scp to rpi-dns01, reload dnsmasq, or register the device in Home Assistant. Each of those is an explicit operator step after review.

## Invocation

```
./register-device.sh <name>-<type> <mac> [--ip 192.168.3.X] [--no-dns] [--dry-run] [--force]
```

- `<name>-<type>` — lowercase, dash-separated, type as suffix (`xmastree-switch`, `livingroom-plug`, `garage-meter`).
- `<mac>` — `aa:bb:cc:dd:ee:ff`, case-insensitive.
- `--ip` — pin a specific IP in `192.168.3.10 – 192.168.3.99`. Default: lowest free IP in that range.
- `--no-dns` — DHCP reservation only; skip the `address=/.../...` DNS record.
- `--dry-run` — print what would be written; don't modify files.
- `--force` — override the MAC/hostname conflict check.

## Example

```sh
# Onboard a smart plug
./register-device.sh xmastree-switch aa:bb:cc:dd:ee:ff

# Output:
# Registered xmastree-switch -> aa:bb:cc:dd:ee:ff -> 192.168.3.10. Commit dhcp-hosts.conf + dns-hosts.conf and sync to rpi-dns01 to take effect.
```

## What it writes

Appends to `dhcp-hosts.conf`:

```
dhcp-host=aa:bb:cc:dd:ee:ff,set:iot,xmastree-switch,192.168.3.10,infinite
```

And, unless `--no-dns`, appends to `dns-hosts.conf`:

```
address=/xmastree-switch.steenburg.net/192.168.3.10
```

Just the one line — `dns-hosts.conf` has a blanket `local=/steenburg.net/` that makes dnsmasq authoritative for the whole zone, so per-name `local=/.../` entries are no longer needed. (Earlier versions of this script wrote both lines.)

`dnsmasq.conf` pulls both files in via `conf-file=/etc/dnsmasq.d/…` directives; they're mounted into the container at that path by `docker-compose.yml`.

## IP allocation

- **Static reservations**: `192.168.3.10 – 192.168.3.99` (90 slots, this script's range).
- **Dynamic pool**: `192.168.3.100 – 192.168.3.200` (dnsmasq's existing DHCP range, untouched).
- `.1` router, `.5` DNS server, `.2–.9` reserved for future infra.

The script scans `dnsmasq.conf`, `dhcp-hosts.conf`, and `dns-hosts.conf` for IPs in the subnet and picks the lowest free one. It doesn't rely on an explicit allocation log.

## Idempotency

- Re-running with the same `<name> <mac>` after a successful run: fails with a conflict message (the MAC is already registered).
- Same MAC, different name: fails (prevents silent hostname reassignment).
- Same name, different MAC: fails (prevents silent device swap).
- All three can be overridden with `--force`.

Conflict detection scans `dhcp-hosts.conf` only — the main `dnsmasq.conf` is for hand-maintained non-IoT entries.

## Operator workflow after a successful run

```sh
# 1. Review the diff
cd ~/service-images/dnsmasq
git diff dhcp-hosts.conf dns-hosts.conf

# 2. Commit
git add dhcp-hosts.conf dns-hosts.conf
git commit -m "add <name>-<type> to IoT reservations"

# 3. Sync to rpi-dns01 and reload (use the established procedure — this
#    doc doesn't repeat it because it hasn't changed). Remember to include
#    dhcp-hosts.conf and dns-hosts.conf in the scp set.
```

## Removing a device

Not currently automated. Remove the `dhcp-host=…` line from `dhcp-hosts.conf` and (if present) the matching `address=…` line from `dns-hosts.conf`, then commit and sync. If demand grows, add a `--remove <name>` mode to the script.

## Related

- `~/service-images/home-assistant/DESIGN.md` — device/network architecture context.
- `~/service-images/CLAUDE.md` — repo conventions (dnsmasq pattern, commit+sync workflow).
- `~/home-assistant-setup-plan.md` — the plan that introduced this script.
