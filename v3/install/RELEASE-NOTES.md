# 3.6.2

Maintenance release fixing LAN IP display when WireGuard is enabled (`[lan-ip]`), plus repository hygiene and privacy cleanup.
Verified live on both test cameras (`IPCAM1` slot `a` with active WireGuard `wg0` and `IPCAM2` slot `b`, both passing `smoke-check.sh --full`).

## What is new in 3.6.2

### Fixed
- **LAN IP address with WireGuard enabled (`[lan-ip]`):** `state.cgi`, `network.cgi`, `mqtt-bridge.sh`, `scripts/mqtt.d/telemetry.sh`, and `controlscripts/https-server` now report the camera's real `wlan0` LAN address instead of the WireGuard tunnel address (`10.99.0.2`). Covered by `tests/test_lan_ip.py`.

### Changed
- **Repository privacy & hygiene:** cleaned remaining private address/host/path references in public files (`1840ec25`), removed `AGENTS.md` from git tracking, added `libFuzzer` corpus caching, and added CI/release badges, a Mermaid architecture diagram, and `docs/engineering-case-study.md`.

## Updating
- **F6 cameras** (3.0.x – 3.6.1): install the signed `tc100-3.6.2-update.tar` from *Settings → Update & backup*.
- **F7 A/B cameras**: install `tc100-3.6.2-f7-update.tar` (writes to the inactive slot with automatic rollback).
