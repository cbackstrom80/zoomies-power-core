# Power Core — Device Firmware

Firmware for the physical Power Core toy. Board: **Seeed XIAO nRF52840
Sense** (Nordic nRF52840, onboard LSM6DS3 IMU, 2MB external QSPI flash).
Built with PlatformIO using the Arduino framework.

Pulled in from a sibling project (`bike-noisemaker`) that had drifted apart
from this repo despite the two being designed together — `tools/wav_to_c.py`'s
expected audio format and the two built-in sound names it bakes in
(`bump`, `speed_loop`) already match `PowerCoreApp`'s `PowerCoreBLE.AudioFormat`
and `SoundPack.builtIns` exactly. This repo is now the canonical home for
ongoing firmware work.

## What's here today

`src/main.cpp` reads the onboard IMU at 50Hz, derives a vibration-RMS "speed"
signal and a dynamic bump threshold from it, and drives a speaker directly
via 8-bit PWM at a 16kHz audio tick — non-blocking, two independent timers in
one `loop()`. Sound data (`src/audio_samples.h`) is generated from
`audio/*.wav` by `tools/wav_to_c.py` and baked into the binary at compile
time; there is no runtime-writable audio storage yet.

**BLE bring-up (Phase 2 minimum) is implemented and hardware-verified.**
`src/main.cpp` advertises the Power Core service and implements Device Info
(read), Live Status (notify, 4Hz riding / 1Hz idle), and Active Sound Slot
(read/write). Also implemented, **build-verified only, not yet tested on a
real board**:

- **Audio transfer** (`ble_audio_chunk`/`ble_transfer_control`) — a real
  BLE chunk-upload protocol matching `BLEManager.swift`'s
  `uploadAudio()`/`sendNextChunk()` exactly, backed by internal flash
  (`Adafruit_LittleFS`/`InternalFS`). Deliberately right-sized to one
  clip, up to `CUSTOM_CLIP_MAX_BYTES` (2.0s @ 16kHz/16-bit mono = 32,000
  bytes) — not the full 3-custom-slot/6-second spec, which needs the
  external 2MB QSPI flash chip. That chip has no driver in this Arduino
  core; writing one is real low-level SPI NOR flash work (chip commands,
  board-specific pin mapping) that needs a physical board to bring up,
  not something to get right blind. A boot-time self-test
  (`audio_storage_selftest()`) empirically verifies InternalFS can hold a
  full-size clip before any upload is accepted, since the real size of
  this board/bootloader's internal FS region wasn't confirmed ahead of
  time. The uploaded clip plays on bump events when its slot
  (`custom1`/`custom2`/`custom3`) is selected via the existing
  `ble_active_sound` characteristic.
- **Persistence** — active voice and voice entitlements now survive a
  power cycle (written to `/settings.bin` on every change), instead of
  resetting to defaults on every reset. Previously RAM-only.
- **Watchdog** — an 8s hardware watchdog (raw `NRF_WDT` registers, not the
  `nrfx_wdt` driver — whether that driver is actually compiled into this
  build wasn't confirmed, so this talks to the always-present peripheral
  registers directly instead of risking a link error) auto-resets the
  chip if `loop()` ever hangs, rather than staying dark until a manual
  reset.
- **Low-power idle** — `loop()` now only busy-polls the 62µs audio
  deadline while a sample is actually due (a bump, click, or voice
  playing); otherwise it drops into `waitForEvent()` between ticks. A
  parked, unridden toy is idle almost all the time it's powered on, so
  this is where most of the real battery-life win is — verified to still
  build clean, **not yet verified for actual current draw on a meter**.

Not implemented: encounter event, real battery sensing (this board
variant has no VBAT pin — needs a hardware revision, not a code fix), real
speed (still a motion-intensity proxy). See
`../PLANNING/IMPLEMENTATION_PLAN.md` (Phase 2) and
`../PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md` for what's next and how it's
sequenced.

Built with PlatformIO Core (`pio run`, `seeed_xiao_nrf52840_sense`
environment): **`[SUCCESS]`, zero warnings**, RAM 6.5%, Flash ~30%.
Confirmed on a real Seeed XIAO nRF52840 Sense board: `Bluefruit.begin()`
returns `true`, all four GATT attributes (`err_t = 0`), advertising starts
and stays running, and the device is reliably discoverable by name and
service UUID from a real macOS CoreBluetooth scan.

**Real hardware bug found and fixed during bring-up:** the first flash of
this BLE code hard-faulted (confirmed via a temporary `HardFault_Handler`
override and boot-trace serial logging) every time inside
`Bluefruit.begin()`, regardless of LF clock source or peripheral init
order. Direct flash reads at the SoftDevice's address range (0x1000-0x26FFF)
showed non-blank data, so the SoftDevice wasn't missing — it was present
but not a working S140 v7.3.0 image (most likely overwritten at some point
by a different firmware stack previously flashed to this same physical
board). Fixed by reflashing Seeed's official combined bootloader+SoftDevice
DFU package
(`Seeed_XIAO_nRF52840_Sense_bootloader-0.6.2_s140_7.3.0.zip` from
[Seeed-Studio/Adafruit_nRF52_Arduino](https://github.com/Seeed-Studio/Adafruit_nRF52_Arduino))
over USB serial DFU using `adafruit-nrfutil` (`pipx install
adafruit-nrfutil`) — no hardware debugger required:

```bash
adafruit-nrfutil dfu serial --package Seeed_XIAO_nRF52840_Sense_bootloader-0.6.2_s140_7.3.0.zip \
  -p /dev/cu.usbmodemXXXX -b 115200 --touch 1200
```

This only needs to be done once per board (assuming nothing overwrites the
bootloader/SoftDevice region again). If a freshly-received or previously
CircuitPython/other-firmware board hard-faults the same way on
`Bluefruit.begin()`, this is the fix.

**Real risk still to verify on hardware:** enabling the SoftDevice lets its
higher-priority FreeRTOS task preempt `loop()`'s low-priority task. Nothing
in this codebase can fix that from inside the sketch — the actual test is
whether the 16kHz audio tick still sounds clean with a BLE central
connected and Live Status notifying at 4Hz. Not yet tested (requires a
connected central, not just a scanner).

Flashing today is manual: double-tap reset to mount the board as a USB drive
(`XIAO-SENSE`), then `pio run --target upload` copies a `.uf2` onto it (see
`platformio.ini`'s `upload_command`).

## Review notes (from pulling this in)

- The IMU integration is correct as committed — it uses Seeed's own
  `LSM6DS3` Arduino library, the right driver for this board's onboard
  sensor. (`../PLANNING/IMPLEMENTATION_PLAN.md`'s Phase 1 previously warned
  about a wrong IMU register map — that warning describes
  `legacy/nrf52840-zephyr-motion/`, not this active firmware, which already
  clears that bar.)
- Bump/speed detection, the dual-rate loop, and the non-blocking bump-over-
  speed-loop audio mixing are all coherent; constants are documented inline.
- No correctness issues found in this pass.

## `legacy/`

Two earlier, superseded explorations, kept for history — not built or
maintained going forward:

- **`esp32-hall-sensor/`** — the original ESP-IDF prototype, before the
  project moved from a generic ESP32 + Hall-effect-sensor design to the
  Seeed XIAO nRF52840 Sense + IMU approach used today.
- **`nrf52840-zephyr-motion/`** — a Zephyr/nRF Connect SDK spike for reading
  a generic LIS3DH-style IMU, superseded by the Arduino/`LSM6DS3` approach in
  `src/main.cpp`.

## Build

```bash
cd DEVICE-FIRMWARE
pio run                    # build
pio run --target upload    # build + flash (double-tap reset first)
pio device monitor         # serial monitor
```
