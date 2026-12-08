# WireGuard peer provisioning runbook

Runbook for adding, revoking, and auditing peers on the `wg-home` tunnel served by `mikro-router`. Related memo: `~/.claude/projects/-home-rsteenbu-service-images/memory/project_wireguard_remote_access.md`.

**Where secrets live:**
- Each peer's full `.conf` (private key + PSK) → **1Password vault `WireGuard`**, one Secure Note per peer, title = peer name.
- `~/wg-keys/peers.json` → **ledger**, non-secret. Peer name, tunnel IP, dates, 1P item id. Source of truth for which tunnel IPs are in use.
- `~/wg-keys/peers.json .server.public_key` → server's public key, inlined in the ledger. Public, not secret.
- `~/wg-keys/<name>-*.key` and `~/wg-keys/<name>.conf` → **should not persist.** They're staged under `$(mktemp -d)` during `add-peer.sh`, wiped on exit, uploaded to 1P instead.

---

## Prerequisites (one-time, already done on n100d)

```bash
sudo apt install -y wireguard-tools qrencode jq
# 1Password CLI (op) — https://developer.1password.com/docs/cli/get-started/
op account add --address my.1password.com --email <your 1p email>
op signin
```

Verify: `op whoami` returns your account. `jq --version` ≥ 1.6.

## Conventions

- **Naming**: `<owner>-<device>-user` — e.g. `richs-phone-user`, `rich-ipad-user`, `jen-phone-user`.
- **Tunnel subnet**: `10.100.0.0/24`. Server is `.1`. Peers are `.10` and up. The script auto-picks the next free host from the ledger.
- **One keypair per device, never shared.** Losing a device = revoke that one peer, not everybody.

## Add a new peer

Driven by `./add-peer.sh`. It generates keys in a temp dir, prints the RouterOS `peers/add` command to stdout, shows a QR on stderr, waits for you to finish the external steps, then uploads the full `.conf` to 1Password and updates the ledger. Private key never touches disk outside the temp dir, which is wiped on exit.

1. **Run the script** (on n100d):

   ```bash
   cd ~/wg-keys
   ./add-peer.sh jen-phone-user          # auto-picks next free 10.100.0.X
   # or: ./add-peer.sh jen-phone-user 15 # to pin a specific host octet
   ```

   First run on a fresh ledger (no `.server.public_key` set) prompts once for the server public key and writes it into `peers.json`. Get it from the router: `/interface/wireguard/print detail where name=wg-home` (the `public-key=` line, NOT `private-key=`).

2. **Paste the printed command into mikro-router.** It's a single `/interface/wireguard/peers/add` line.

3. **Save router config** (also printed by the script):

   ```
   /system/backup/save name=wg-peer-add-<name>-<YYYYMMDD>
   ```

4. **Transfer the config to the device.** The script shows both paths:
   - **Phone/tablet:** scan the QR with the WireGuard app.
   - **Laptop:** `scp n100d:/tmp/wg-stage-<name>-XXXXXX/<name>.conf ~/Downloads/` → WireGuard app → **Import Tunnel(s) from File...** → delete the downloaded file afterwards.

5. **Set up On-Demand Activation** so the tunnel auto-disables on home Wi-Fi.

   - **iOS:** tap tunnel → **On-Demand Activation** → enable **On Demand** + **Cellular** + **Wi-Fi** → **Except these SSIDs:** add `Herkimer-home`.
   - **macOS:** select tunnel → **Edit** → **On-Demand Activation** → check **Ethernet** / **Wi-Fi** → **SSIDs** → **Any SSID except these** → add home SSIDs.

6. **Test** (disconnect from home Wi-Fi first):

   ```
   ping 192.168.1.1
   dig home.steenburg.net         # should return 192.168.1.12 (split-DNS)
   ```

   On mikro-router: `/interface/wireguard/peers/print detail where comment="<name>"` — look for `current-endpoint-address`, recent `last-handshake`, `rx/tx > 0`.

7. **Press ENTER back in the add-peer.sh prompt.** The script uploads the full `.conf` to the 1Password `WireGuard` vault as a Secure Note (title = peer name), appends the ledger, and wipes the staging dir.

**Aborting:** Ctrl+C before pressing ENTER wipes the staging dir without touching 1P or the ledger. If you already ran the router command or imported on the device, revoke those out of band.

**If upload fails:** the script preserves the staging dir and prints a manual-retry command. Finish the upload, `shred -u` the staging files, and manually append the ledger entry.

---

## Revoke a peer

Driven by `./revoke-peer.sh`. Looks up the peer in the ledger, prints RouterOS removal commands to stdout, then archives the 1P item and marks the ledger. Archived 1P items are recoverable in 1Password for ~30 days.

1. **Run the script** (on n100d):

   ```bash
   cd ~/wg-keys
   ./revoke-peer.sh jen-phone-user          # interactive
   # or: ./revoke-peer.sh jen-phone-user -y # no confirm prompt
   ```

2. **Paste the printed commands into mikro-router** (print + remove + backup).

3. **Confirm the deletion prompt** on n100d (or pass `-y` upfront). The script archives the 1P item, marks `revoked=<today>` + nulls `op_item` in the ledger, and removes any legacy local files for the peer.

4. **Delete the tunnel profile on the revoked device** if you still have physical access.

---

## Audit — who currently has access?

**From the ledger (local, instant):**

```bash
jq '.peers[] | select(.revoked == null)' ~/wg-keys/peers.json
```

**From 1Password (authoritative on secrets):**

```bash
op item list --vault WireGuard --tags wireguard
```

**From mikro-router (authoritative on access):**

```
/interface/wireguard/peers/print where interface=wg-home
/interface/wireguard/peers/print detail where interface=wg-home
```

Any `comment=` on the router without a ledger entry is a provisioning gap. Any ledger entry without a matching `comment=` is a stale ledger row.

---

## Migration (one-time, from local-only to 1P)

`./migrate-to-1p.sh` uploads any ledger peer whose `op_item` is null and whose local `.conf` is still present, then deletes the four local files for that peer. Idempotent — safe to re-run; already-migrated peers are skipped.

```bash
cd ~/wg-keys
./migrate-to-1p.sh          # interactive confirm
# or: ./migrate-to-1p.sh -y # no prompt
```

It creates the `WireGuard` vault on first run if it doesn't exist.

---

## Key backup

Peer private keys exist in two places: the 1Password vault, and the device the peer is provisioned onto. The local `~/wg-keys/` directory is **not** a copy — it's a staging area wiped per-invocation of `add-peer.sh`.

1Password is the durable backup. If a device is lost, the recovery path is:
1. Fetch the peer's `.conf` from 1P: `op item get <name> --fields notesPlain` or via the 1P UI.
2. Re-import on the new/replacement device.

If both the device AND the 1P item are lost, revoke the peer and provision a new one — the keys cannot be recovered from the router.

Never commit `~/wg-keys/peers.json` to git. It's not a secret, but it names your peers and tunnel layout.

---

## Gotchas

- **Tunnel-down means DNS fails** on the peer side, because `DNS = 192.168.1.5` is only reachable through the tunnel. "VPN appears on but nothing resolves" → check the tunnel is actually handshaking; turning VPN off restores DNS.
- **Home-Wi-Fi hairpin**: `home.steenburg.net` resolves internally to `192.168.1.12` (n100d), not `192.168.1.1` (mikro-router where WG listens). Trying to establish the tunnel from home Wi-Fi fails. On-Demand Activation with home-SSID exclusion makes this moot.
- **AllowedIPs symmetry**: the client's `AllowedIPs` lists what to route through the tunnel. The server's `allowed-address` on each peer lists what source IPs are accepted from that peer — anti-spoofing, not the same list. Server side is always just the peer's own `/32`.
- **`op` session expiry**: desktop/CLI sessions time out. If a script fails with "not signed in," run `op signin` and retry. The scripts preserve work on failure.
- **Ledger ≠ truth for secrets**: `peers.json` tracks who exists and which IP they have. It does NOT hold any key material. If someone reads the ledger they learn the peer list, not the secrets.
