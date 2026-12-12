# Runbook: HighPiTemperature

Fired when a host's avg temperature exceeds 75°C sustained for 10 min.

## Thermal thresholds on Pi 4

- 80°C: soft throttle (CPU clocked down)
- 85°C: hard throttle (significant slowdown)
- 90°C+: shutdown risk

75°C is the "pay attention" line — not dangerous but above normal.

## First checks

1. `vcgencmd measure_temp` on the Pi — confirm live reading.
2. `uptime` and `top` — any runaway process consuming CPU?
3. Physical check: is the Pi in a cabinet or near something warm? Is the
   heatsink loose?
4. Ambient: a summer heatwave day often pushes idle temps to 65°C; add 10°C
   of real load and we're here.

## Fixes

- Restart the hot process — the CPU-drain is often a stuck container.
- Move the Pi, add a fan, or re-seat the heatsink.
- If it's `voron` (klipper), a long print at high ambient is expected to
  trigger; consider silencing the alert for voron during a print.
