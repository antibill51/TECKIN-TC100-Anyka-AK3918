# 3.6.1

Full F7 A/B flash lifecycle, SD-less F6 → F7 migration, dual F6/F7 CI builds, and quality/security polish.
Validated across a **21–22 h overnight soak** on both test cameras (`IPCAM1` on slot `b`, `IPCAM2` migrated without an SD card to slot `a`; zero drops, zero kernel errors).

## What is new in 3.6.1

### F7 A/B flash & migration
- **Complete A/B update lifecycle:** `update66.sh` adds strict F6 vs F7 DTB cross-layout guards, generalizes all backup/size/prune loops to `target_stack()`, and persists the newly written inactive slot as pending (`ab-slot.sh set-pending <slot> 2`).
- **Initramfs slot selection & confirmation:** `S39tc100-linux66` + `build-rootfs66.sh` bundle `/usr/sbin/ab-slot`, read `ab-slot.state` read-only from `cfga`/`cfgb`, boot the selected slot, and automatically fall back to the sibling slot on failure. `boot-guard` decrements `tries_left` and marks the slot healthy after `BG_OK_S`.
- **Dynamic 64 KiB settings slots:** `cfg-persist` computes `SLOT_MAX` from `/sys/class/mtd/cfga|cfgb/size` (`36,000 B` on F6, `64,672 B` on F7); `initrd-rescue` supports per-partition slot size and `stack_a`/`stack_b` rescue images.
- **SD-less F6 → F7 migration:** `migrate-f6-to-f7.sh` adds `--build-slices` and RAM-resident `--apply` with byte-for-byte host tests and a `hsqs` header guard on F6 `vendor`.

### Quality, security & CI
- **Dual F6 + F7 CI builds:** `build-firmware.yml` and `v3/build-release.sh` now emit both `oipc.img`/`tc100-3.6.1-update.tar` (F6) and `oipc-f7.img`/`tc100-3.6.1-f7-update.tar` (F7 A/B) from the same `zImage`.
- **`sign_update.py`:** uses `gh auth status --active` (with fallback for older `gh` CLIs) so expired inactive GitHub accounts no longer block `sign-release.sh`.
- **Wi-Fi WEXT warning:** `scripts/wifi-signal.sh` adds an `nl80211` fast-path used by `scripts/mqtt.d/health.sh` to eliminate the `mqtt-bridge.sh` WEXT warning in `dmesg` while preserving `httpfront` dash parity.
- **CodeQL & workflow hygiene:** explicit `permissions: contents: read` on `build-base-rootfs.yml`, `size_t` cast in `rtsp_isp.c` `post_copy()`, grouped monthly Dependabot PRs targeting `DEV`, F6/F7 fields in PR/issue templates, and stale remote branches cleaned up.
- **Documentation:** refreshed `README.md` with summary highlights and reusable open-source building blocks; updated stale `cmp.b` note in `docs/hardware-variants.md`.

## Updating
- **F6 cameras** (3.0.x – 3.6.0): install the signed `tc100-3.6.1-update.tar` from *Settings → Update & backup*.
- **F7 A/B cameras**: install `tc100-3.6.1-f7-update.tar` (writes to the inactive slot with automatic rollback).
