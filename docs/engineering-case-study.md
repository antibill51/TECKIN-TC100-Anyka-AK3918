# Engineering Case Study — Replacing Proprietary Cloud Firmware on a \$15 IP Camera

A technical summary of the constraints, hardware root-cause investigations, and architecture decisions behind the
free Linux 6.18 LTS firmware for the **TECKIN TC100** (`Anyka AK3918EV300`, `JX-F23`, `RTL8188FU`).

---

## 1. Constraints

| Constraint | Value / Reality |
|---|---|
| SoC | `Anyka AK3918EV300` (single-core ARM926EJ-S @ 480 MHz, no MMU-heavy headroom) |
| RAM | **64 MiB DDR2** shared between kernel, DMA video buffers, encoder pool, and user space |
| Flash | **8 MiB SPI NOR** (`4 KiB` erase blocks) — holds bootloader, kernel, initramfs, rootfs, tuning, settings |
| Bootloader | Vendor U-Boot (`2013.10.0-AK_V3.0.05`), **never rewritten**; truncates `bootargs` at **256 bytes** |
| Field access | No serial console in normal operation; recovery must work unattended over Wi-Fi / SD |
| Goal | Zero proprietary blobs, zero cloud dependency, modern LTS kernel & TLS, reproducible builds |

---

## 2. Hardest Engineering Problems Solved

### Silicon clock instability (640 MHz → 480 MHz)
Under the vendor 4.4 core PLL setting (**640 MHz**), 2 of 4 one-hour H.265 stress runs crashed with corrupted registers.
Lowering the core PLL to **480 MHz** (`SYSCTRL 0x08 = 0x010213f0`, ASIC 120 MHz) eliminated the failure completely
(**6 of 6** runs survived up to 2 h continuous encoding). The 480 MHz setting is compiled in as the kernel default.

### Eliminating every proprietary vendor library
The stock firmware relied on closed uClibc vendor libraries (`libakvenc`, `libakaudio`, `libisp`) tied to Linux 3.4.35.
The free stack replaces them with:
- Mainlined-style **Linux 6.18.67 LTS** driver series (`patches/kernel-6.18/series/`): polled SPI NOR, ALSA audio (`hw:0,0`), `JX-F23` MIPI + GPIO 49 sensor reset, and `RTL8188FU` Wi-Fi.
- Free hardware **H.265 / H.264 / JPEG** encoder (`src/h265enc/freeenc.h`, `src/libakuio/`), driving the ASIC directly under `musl` 1.2.6.
- Hardware ISP sub-channel (`640×360`) for zero-CPU secondary stream encoding.

### Symmetric A/B flash (`F7`) without touching U-Boot
On an 8 MiB SPI NOR device with a locked vendor bootloader, every byte matters:
- `mtd0..mtd4` (`boot`, `kernel`, `mac`, `env`, `initrd`) remain **byte-identical** to the previous F6 layout.
- The remaining `3,952,640 B` (`0x43b000..0x800000`) are partitioned into symmetric **`stack_a` / `stack_b`** (`1,852 KiB` each), **`vendor`** (`28 KiB` for sensor tuning), and **`cfga` / `cfgb`** (`64 KiB` each, up from `36 KiB`).
- Because U-Boot cannot switch slots, the **initramfs** (`S39tc100-linux66` + `/usr/sbin/ab-slot`) reads `ab-slot.state` read-only from `cfga`/`cfgb`, boots the selected/pending slot, and falls back to the sibling slot on any failure.
- In user space, `boot-guard` decrements `tries_left` and confirms the slot healthy after `BG_OK_S` (300 s).
- **SD-less migration:** `migrate-f6-to-f7.sh --apply` builds 4 KiB-aligned slices in RAM, verifies byte-exact reconstruction in host tests (`tests/test_f7_migrate.py`), writes with `flashw -m` read-back MD5 checks, and reboots straight into F7 A/B — proven live on a card-less camera (`IPCAM2`).

### Surviving `bootargs` truncation & unattended recovery
- All validated kernel parameters (`ak39_vi.sub_channel=1`, `ak39_vi.slots=3`, `ak39_venc.pool=9600K`) are **compiled-in C defaults** rather than fragile command-line flags.
- `initrd-rescue` verifies `stack`/`stack_a`/`stack_b` before mounting, starts a LAN-only rescue telnet with credentials read read-only from `cfga`/`cfgb`, and never writes flash automatically.
- `boot-guard` enters safe mode (Wi-Fi, web, SSH only) after 3 consecutive short boots.

---

## 3. Security & Supply Chain

| Layer | Implementation |
|---|---|
| Transport | `tc100-httpsd` with **Mbed TLS 4.1 LTS** (TLS 1.3 / 1.2, ChaCha20-Poly1305), `Host` header DNS-rebinding check |
| Updates | **Ed25519** signed packages (`src/sigcheck/` Monocypher, `UPDATE_REQUIRE_SIG=1`), strict F6 ↔ F7 DTB cross-layout guard |
| Memory safety | `HARDEN=1` (`-fstack-protector-strong`, `-z now` full RELRO) verified by CI on shipped ARM binaries |
| Fuzzing | **13 `libFuzzer` targets** (ASan + UBSan) covering RTSP, HTTP, ONVIF, MQTT, STUN/SDP/DTLS, and mDNS |
| Privilege drop | Non-root execution for ONVIF, WebRTC, mDNS, and log forwarding (`PRIVDROP=1`) |
| Supply chain | Full commit-SHA pinning on all GitHub Actions, SHA-256 verification on all fetched sources, reproducible builds (`SOURCE_DATE_EPOCH`), CycloneDX SBOM + weekly CVE report |

---

## 4. Measured Results (`v3.6.1`)

- **Memory headroom:** `12–17 MiB` `MemAvailable` on a 64 MiB device with RTSP, ONVIF, MQTT, HTTP/HTTPS, and `supervisord` running.
- **Reliability:** 21–22 h continuous overnight soak across both test cameras on native F7 A/B flash (`0` dropped frames, `0` kernel errors, `smoke-check.sh --full` passing).
- **Build & verification:** ~2 min cached firmware CI builds (dual **F6 + F7** uImages from one `zImage`), **4 parallel Python regression shards** + `qemu-arm` `musl` / `httpfront` parity tests + `Node` frontend tests.
- **Repository hygiene:** `0` secret-scanning alerts, `0` open Dependabot alerts, modular C/shell/JS layout (`src/tc100rtsp/`, `src/onvifd/`, `scripts/mqtt.d/`, `scripts/state.d/`, `scripts/action.d/`, `src/webui/settings/`).
