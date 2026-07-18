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

**BLE bring-up (Phase 2 minimum) has a first pass implemented, and now
compiles clean.** `src/main.cpp` advertises the Power Core service and
implements Device Info (read), Live Status (notify, 4Hz riding / 1Hz
idle), and Active Sound Slot (read/write, storage only — writing it doesn't
change playback yet, deliberately deferred until sound packs are real).
Not implemented: audio chunk transfer, transfer control, encounter event,
real battery sensing (this board variant has no VBAT pin), real speed
(still a motion-intensity proxy). See
`../PLANNING/IMPLEMENTATION_PLAN.md` (Phase 2) and
`../PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md` for what's next and how it's
sequenced.

Built with PlatformIO Core (`pio run`, `seeed_xiao_nrf52840_sense`
environment): **`[SUCCESS]`, zero warnings**, RAM 6.5% (16,208 / 248,832
bytes), Flash 29.9% (243,996 / 815,104 bytes) — confirms the
`POWERCORE_FLASH_TOTAL_BYTES` constant in `src/main.cpp` matches the
board's actual usable flash exactly. This only proves the code is valid
C++ against the real Bluefruit52Lib/nRF52 Arduino core APIs — it has
**not** run on physical hardware yet, so pairing and the SoftDevice/audio-
tick interaction below are still unverified.

**Real risk to verify on hardware, not just "does it compile":** enabling
the SoftDevice lets its higher-priority FreeRTOS task preempt `loop()`'s
low-priority task. Nothing in this codebase can fix that from inside the
sketch — the actual test is whether the 16kHz audio tick still sounds
clean with a BLE central connected and Live Status notifying at 4Hz.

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
