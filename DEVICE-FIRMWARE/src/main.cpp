// =============================================================================
// Zoomies Bike Noisemaker — v3: Properly timed PCM audio engine
// Board: Seeed XIAO nRF52840 Sense
// =============================================================================

#include <Arduino.h>
#include <bluefruit.h>
#include <math.h>
#include <string.h>
#include <Adafruit_LittleFS.h>
#include <InternalFileSystem.h>
#include "LSM6DS3.h"
#include "Wire.h"

using namespace Adafruit_LittleFS_Namespace;

// Single source of truth for the BLE wire contract, shared with the app
// side (mirrored in IOS-APP-CODE/PowerCoreApp/Bluetooth/BLEConstants.swift)
// — including it directly means this firmware's struct layout can never
// silently drift from what the app decodes.
#include "../../FirmwareContract/powercore_ble_protocol.h"

#if __has_include("audio_samples.h")
  #include "audio_samples.h"
  #define HAS_PCM_AUDIO 1
#else
  #define HAS_PCM_AUDIO 0
#endif


// =============================================================================
// CONFIGURATION
// =============================================================================

#define SPEAKER_PIN         2       // D0 (P0.02) → amp signal in

// First firmware build that speaks the Power Core BLE contract at all.
#define FW_VERSION_MAJOR    1
#define FW_VERSION_MINOR    0

// == PowerCoreBLE.ModelType.bikeToyV1 on the app side. NOT the
// powercore_core_kind enum from the contract header (POWERCORE_ROCKET
// etc.) — that's for collectible Core types, unrelated to device model.
#define POWERCORE_MODEL_TYPE 0x01

// From seeed_xiao_nrf52840_sense.json's upload.maximum_size — the app-
// usable flash after the SoftDevice + bootloader, already reconciled
// against their overhead (a few KB off from naively reading the linker
// script's FLASH region).
#define POWERCORE_FLASH_TOTAL_BYTES 815104UL

// Bump threshold — dynamic: base + (current vibration level × scale factor).
// On a smooth road (low vib) threshold stays near BASE → sensitive to bumps.
// On a rough road (high vib) threshold rises → only big hits trigger.
// This keeps the experience "more speed, less bump" on rough surfaces.
#define BUMP_BASE           0.28f   // minimum spike needed above baseline
#define BUMP_VIB_SCALE      5.0f    // how aggressively threshold rises with roughness
#define BUMP_COOLDOWN_MS    600     // ms to ignore bumps after one fires

// Vibration-based speed detection (RMS of g fluctuations around baseline).
// At rest on a desk this is ~0.001–0.003. In a moving car ~0.01–0.05+.
#define VIB_THRESHOLD       0.004f  // below this = sitting still
#define VIB_FULL            0.05f   // at this RMS = full pitch
#define VIB_EMA_ALPHA       0.2f    // how fast the vibration meter responds

// Slow DC baseline tracker — used to detect bumps as spikes above the mean
#define SPEED_EMA_ALPHA     0.02f

// Audio sample rate — must match what wav_to_c.py was set to (16kHz)
#define AUDIO_SAMPLE_RATE_HZ  16000
#define SAMPLE_PERIOD_US      (1000000UL / AUDIO_SAMPLE_RATE_HZ)  // 62µs

// Pitch range: multiplier applied to the source sample playback rate
#define PITCH_MIN  1.0f   // minimum pitch = original sample speed (always audible)
#define PITCH_MAX  1.8f   // fast speed = higher pitch

// Movement click tick rate range (see AUDIO_CLICK_TIER_TABLE in
// audio_samples.h, from tools/wav_to_c.py's tier-group support) — a
// discrete click repeats at this rate while in motion, with the loudness
// tier chosen from speed_norm. Same linear-interpolation shape as
// PITCH_MIN/PITCH_MAX above.
#define TICK_PERIOD_MAX_MS  400   // slowest tick rate (just barely in motion)
#define TICK_PERIOD_MIN_MS  100   // fastest tick rate (top intensity)

// Core Voices — see PLANNING plan doc "Core Voices — Unlockable
// Synthesized Sounds". Voice 0 is the free click-tier engine above
// (PCM, unchanged); voices 1..35 are real-time synthesized (VOICE_TABLE
// below) and gated by g_unlocked_voices_bitmap. 5 voices ship unlocked
// by default: 0 (click_tier_engine), 1 (rocket_core), 2 (dragon_core),
// 9 (ion_engine), 26 (heartbeat_core) — bits 0,1,2,9,26.
#define VOICE_COUNT 36
#define VOICE_DEFAULT_UNLOCKED_BITMAP 0x4000207ULL

// IMU is read at 50Hz (every 20ms). Audio runs at 16kHz independently.
#define IMU_PERIOD_US       20000UL

// Watchdog: if loop() ever hangs (bad input, stuck peripheral wait, etc.)
// the chip self-resets instead of staying dark until someone finds a
// reset button. 8s is generous relative to every real cadence in loop()
// (62us audio / 20ms IMU / 250ms-1s status) -- it only fires on a genuine
// hang, never on normal jitter.
#define WATCHDOG_TIMEOUT_MS 8000UL

// Custom audio clip storage (see "AUDIO TRANSFER" section below). Right-
// sized to what's actually verified available on this board's internal
// flash filesystem (see audio_storage_selftest()) -- NOT the full 3-slot/
// 6-second spec, which needs the external QSPI flash chip. That chip has
// no driver in this Arduino core; writing one is real low-level SPI NOR
// flash work that needs hardware-in-loop bring-up, out of scope here.
// See DEVICE-FIRMWARE/README.md.
#define CUSTOM_CLIP_MAX_BYTES  32000UL   // 2.0s @ 16kHz/16-bit mono
#define CUSTOM_CLIP_PATH       "/custom_clip.pcm"
#define SELFTEST_PATH          "/selftest.pcm"

// Persisted settings (active voice, entitlements, custom clip metadata) --
// versioned so a future field addition can detect and discard an
// old-layout file instead of misreading it.
#define SETTINGS_PATH    "/settings.bin"
#define SETTINGS_VERSION 1


// =============================================================================
// GLOBAL STATE
// =============================================================================

LSM6DS3 imu(I2C_MODE, 0x6A);

float g_smooth      = 1.0f;   // slow DC baseline of g-force
float vib_ema       = 0.0f;   // EMA of squared deviation = vibration power
float vib_rms       = 0.0f;   // sqrt of above — the "speed" signal
float speed_norm    = 0.0f;   // 0–1 normalised speed level
bool  in_motion     = false;

// Audio state machine
// The bump sound preempts the speed loop but both are tracked non-blocking.
float    bump_pos        = -1.0f;  // <0 = no bump playing; ≥0 = position in AUDIO_BUMP
float    bump_pitch      = 1.0f;
float    loop_pos        = 0.0f;   // position in the speed loop (fractional sample index)
float    loop_pitch      = 1.0f;
uint32_t last_bump_ms    = 0;      // millis() when the last bump fired (cooldown)

// Movement click tick state — bump still preempts this, same as it
// preempts the (now unused, kept in place) speed loop. See AUDIO_CLICK_TIER_TABLE.
float    tick_pos          = -1.0f;  // <0 = no tick playing; >=0 = position in current tier's sample
float    tick_period_ms    = TICK_PERIOD_MAX_MS;
uint32_t next_tick_due_ms  = 0;
uint32_t current_tick_tier = 0;      // which AUDIO_CLICK_TIER_TABLE entry is currently playing

// Core Voices — which voice is selected and which the toy is entitled to
// play. Bump still preempts voice playback exactly like it preempts the
// click-tier engine. See VOICE_TABLE below and synth_tick().
volatile uint8_t  g_active_voice            = 0;  // default: free click-tier engine
volatile uint64_t g_unlocked_voices_bitmap  = VOICE_DEFAULT_UNLOCKED_BITMAP;

// Voice synthesis runtime state (only one voice plays at a time). Each
// oscillator/LFO has its own phase accumulator (wrapped 0..1, not raw
// elapsed time) so long uptimes never lose floating-point precision the
// way naively computing sin(2*pi*f*t) from a growing t would.
float    voice_phase         = 0.0f;
float    voice_phase_detune  = 0.0f;
float    voice_phase_sub     = 0.0f;
float    voice_vibrato_phase = 0.0f;
float    voice_tremolo_phase = 0.0f;
float    voice_chug_phase    = 0.0f;
float    voice_noise_state   = 0.0f;
float    voice_held_sample   = 0.0f;
uint32_t voice_hold_counter  = 0;   // grain: samples remaining before recompute
uint32_t voice_hold_len      = 1;

// BLE — Power Core custom GATT service (see FirmwareContract/).
BLEService        ble_powercore_svc      = BLEService(POWERCORE_SERVICE_UUID);
BLECharacteristic ble_device_info        = BLECharacteristic(POWERCORE_DEVICE_INFO_UUID);
BLECharacteristic ble_live_status        = BLECharacteristic(POWERCORE_LIVE_STATUS_UUID);
BLECharacteristic ble_active_sound       = BLECharacteristic(POWERCORE_ACTIVE_SOUND_UUID);
BLECharacteristic ble_active_voice       = BLECharacteristic(POWERCORE_ACTIVE_VOICE_UUID);
BLECharacteristic ble_voice_entitlements = BLECharacteristic(POWERCORE_VOICE_ENTITLEMENTS_UUID);
BLECharacteristic ble_audio_chunk        = BLECharacteristic(POWERCORE_AUDIO_CHUNK_UUID);
BLECharacteristic ble_transfer_control   = BLECharacteristic(POWERCORE_TRANSFER_CONTROL_UUID);

// Audio transfer -- app -> device custom clip upload. Protocol mirrors
// IOS-APP-CODE/PowerCoreApp/Bluetooth/BLEManager.swift's uploadAudio()/
// sendNextChunk() exactly (transcribed from that file, not the slightly
// stale doc comment in BLEConstants.swift -- see the fix alongside this
// change). Chunks arrive strictly in order (the app waits for each
// write's response before sending the next), so no sequencing/reassembly
// beyond appending in arrival order is needed.
bool     g_transfer_active       = false;
uint8_t  g_transfer_slot         = 0;
uint32_t g_transfer_total_bytes  = 0;
uint32_t g_transfer_received     = 0;
File     g_transfer_file(InternalFS);

// Result of audio_storage_selftest(), checked once at boot -- beginUpload
// refuses new transfers if this is false rather than accepting an upload
// likely to fail or corrupt partway through.
bool     g_storage_ok = false;

// The currently-stored custom clip, if any (0 = none). Loaded into RAM at
// boot (or right after a successful transfer) so playback in audio_tick()
// is plain array indexing, same as the baked-in AUDIO_BUMP -- LittleFS
// reads are not fast enough for sample-by-sample access at 16kHz.
uint8_t  g_custom_clip_slot   = 0;
uint32_t g_custom_clip_bytes  = 0;
static int16_t g_custom_clip_buffer[CUSTOM_CLIP_MAX_BYTES / 2];

// Written on the BLE stack's task via ble_active_sound_write_callback(),
// read every audio_tick() on the loop() task — different FreeRTOS tasks,
// but a single-byte aligned access is already atomic on Cortex-M4, so no
// lock is needed. volatile only, so the compiler doesn't cache it across
// the tight loop. Storage-only for now — see ble_active_sound_write_callback().
volatile uint8_t g_active_sound_slot = 0x01;  // default: speedLoop
uint16_t         g_status_sequence   = 0;


// =============================================================================
// I2C BUS RECOVERY
// =============================================================================
static void i2c_bus_recover() {
  pinMode(27, OUTPUT); digitalWrite(27, HIGH);
  pinMode(7,  OUTPUT); digitalWrite(7,  HIGH);
  delay(5);
  for (int i = 0; i < 9; i++) {
    digitalWrite(27, LOW);  delayMicroseconds(5);
    digitalWrite(27, HIGH); delayMicroseconds(5);
  }
  digitalWrite(7,  LOW);  delayMicroseconds(5);
  digitalWrite(27, HIGH); delayMicroseconds(5);
  digitalWrite(7,  HIGH); delayMicroseconds(5);
  pinMode(27, INPUT_PULLUP);
  pinMode(7,  INPUT_PULLUP);
  delay(10);
}


// =============================================================================
// STARTUP TONE (square wave — used only during setup)
// =============================================================================
static void playTone(uint32_t freq, uint32_t duration_ms) {
  if (freq == 0) { delay(duration_ms); return; }
  uint32_t half_us = 500000UL / freq;
  uint32_t cycles  = (duration_ms * 1000UL) / (half_us * 2);
  for (uint32_t i = 0; i < cycles; i++) {
    digitalWrite(SPEAKER_PIN, HIGH); delayMicroseconds(half_us);
    digitalWrite(SPEAKER_PIN, LOW);  delayMicroseconds(half_us);
  }
}


// =============================================================================
// VOICE TABLE — Core Voices, real-time synthesized (see synth_tick() below).
// Transcribed directly from this session's simulate_hum_variants.py /
// simulate_engine_variants.py preset lists — same names, same numbers, so
// on-device behavior matches the demo WAVs in ~/Downloads/PowerCore_*_Variants/.
// All fields default to 0 (disabled) when omitted — each optional feature
// (sub-bass, detune, noise, tremolo, chug, grain, drive) is gated by its
// own "amount" field being nonzero, so most presets only set a handful of
// the ~20 possible fields.
// =============================================================================
typedef struct {
  const char* name;
  float   f_min, f_max;                    // Hz, interpolated by speed_norm
  uint8_t harmonic_count;
  float   harmonic_n[5];                   // multiplier of the fundamental
  float   harmonic_amp[5];
  float   vibrato_hz, vibrato_depth;        // pitch wobble
  float   shimmer_ratio, shimmer_max_amp;   // extra overtone, scales with speed_norm^2
  float   idle_amp, max_amp;                // amplitude range across speed_norm 0..1
  float   sub_bass_divisor, sub_bass_amp;   // extra oscillator at freq/divisor
  float   detune_cents, detune_amp;         // second slightly-detuned oscillator (beating)
  float   noise_amp, noise_filter_coef;     // filtered noise texture
  float   tremolo_hz, tremolo_depth;        // amplitude wobble (sine)
  float   chug_hz_min, chug_hz_max, chug_floor; // rhythmic pulse gate (exponential decay)
  float   grain_min, grain_max;             // sample-and-hold downsample factor
  float   drive;                            // tanh soft-clip amount
} VoicePreset;

static const VoicePreset VOICE_TABLE[VOICE_COUNT] = {
  // 0: click-tier engine — special-cased in audio_tick(), fields unused.
  { "click_tier_engine", 0,0, 0, {0,0,0,0,0}, {0,0,0,0,0}, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0, 0 },
  // --- 8 matched to existing Core personalities ---
  { "rocket_core", 140.0f,380.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.4f,0.2f,0,0}, 6.5f,0.01f, 6.0f,0.22f, 0.12f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "dragon_core", 60.0f,180.0f, 4, {1.0f,2.0f,3.0f,4.0f,0}, {1.0f,0.5f,0.35f,0.2f,0}, 2.5f,0.02f, 5.0f,0.05f, 0.18f,0.85f, 2.0f,0.4f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "ghost_core", 100.0f,260.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.15f,0,0,0}, 1.2f,0.03f, 7.0f,0.1f, 0.1f,0.55f, 0.0f,0.0f, 0.0f,0.0f, 0.06f,0.9f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "storm_core", 90.0f,300.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.3f,0.25f,0,0}, 7.0f,0.025f, 5.5f,0.15f, 0.14f,0.85f, 0.0f,0.0f, 25.0f,0.6f, 0.04f,0.9f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "phoenix_core", 110.0f,320.0f, 4, {1.0f,2.0f,3.0f,4.0f,0}, {1.0f,0.45f,0.3f,0.12f,0}, 4.0f,0.015f, 6.0f,0.28f, 0.14f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "titan_core", 50.0f,140.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.4f,0,0,0}, 1.0f,0.01f, 4.0f,0.03f, 0.22f,0.9f, 2.0f,0.6f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "prism_core", 160.0f,420.0f, 3, {1.0f,3.0f,5.0f,0,0}, {1.0f,0.3f,0.15f,0,0}, 3.0f,0.008f, 8.0f,0.3f, 0.1f,0.75f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "void_core", 45.0f,110.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.1f,0,0,0}, 0.8f,0.01f, 4.0f,0.0f, 0.04f,0.55f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  // --- 12 broader hum palette ---
  { "ion_engine", 150.0f,340.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.25f,0,0,0}, 8.0f,0.006f, 6.0f,0.12f, 0.13f,0.8f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "plasma_drift", 100.0f,250.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.35f,0.2f,0,0}, 2.0f,0.02f, 5.0f,0.1f, 0.15f,0.8f, 0.0f,0.0f, 12.0f,0.7f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "quantum_pulse", 120.0f,300.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.3f,0,0,0}, 5.0f,0.01f, 6.0f,0.15f, 0.12f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 6.0f,0.35f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "nebula_wash", 90.0f,220.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.2f,0,0,0}, 1.5f,0.025f, 6.5f,0.12f, 0.1f,0.6f, 0.0f,0.0f, 0.0f,0.0f, 0.1f,0.9f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "warp_core", 70.0f,420.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.4f,0.25f,0,0}, 3.5f,0.015f, 6.0f,0.3f, 0.14f,0.9f, 2.0f,0.25f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "cyber_hive", 130.0f,310.0f, 5, {1.0f,2.0f,3.0f,4.0f,5.0f}, {1.0f,0.5f,0.4f,0.3f,0.2f}, 9.0f,0.008f, 5.0f,0.1f, 0.13f,0.8f, 0.0f,0.0f, 18.0f,0.5f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "solar_flare", 160.0f,400.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.35f,0.2f,0,0}, 7.5f,0.018f, 7.0f,0.32f, 0.13f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "deep_orbit", 55.0f,130.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.25f,0,0,0}, 0.6f,0.012f, 5.0f,0.04f, 0.16f,0.65f, 2.0f,0.3f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "static_field", 110.0f,290.0f, 4, {1.0f,2.0f,3.0f,4.0f,0}, {1.0f,0.45f,0.35f,0.25f,0}, 5.5f,0.02f, 5.0f,0.14f, 0.13f,0.8f, 0.0f,0.0f, 0.0f,0.0f, 0.08f,0.9f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "crystal_resonance", 180.0f,440.0f, 3, {1.0f,3.0f,5.0f,0,0}, {1.0f,0.2f,0.1f,0,0}, 2.5f,0.005f, 9.0f,0.25f, 0.08f,0.7f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "magma_core", 65.0f,170.0f, 4, {1.0f,2.0f,3.0f,4.0f,0}, {1.0f,0.55f,0.4f,0.25f,0}, 1.8f,0.02f, 4.5f,0.06f, 0.17f,0.88f, 2.0f,0.35f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "aurora_wave", 100.0f,260.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.3f,0.15f,0,0}, 1.5f,0.02f, 6.5f,0.2f, 0.12f,0.78f, 0.0f,0.0f, 9.0f,0.65f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  // --- 15 engine/blast/pulse palette ---
  { "thruster_ignition", 70.0f,220.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.4f,0,0,0}, 3.0f,0.02f, 5.0f,0.1f, 0.1f,0.95f, 0.0f,0.0f, 0.0f,0.0f, 0.55f,0.85f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 2.2f },
  { "combustion_engine", 80.0f,200.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.5f,0.3f,0,0}, 0.0f,0.0f, 4.0f,0.0f, 0.12f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.15f,0.8f, 0.0f,0.0f, 2.0f,14.0f,0.25f, 0.0f,0.0f, 0.0f },
  { "turbine_spool", 180.0f,520.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.3f,0,0,0}, 5.0f,0.01f, 6.0f,0.15f, 0.08f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.35f,0.6f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 0.0f },
  { "afterburner", 90.0f,260.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.5f,0.35f,0,0}, 4.0f,0.02f, 5.0f,0.15f, 0.1f,1.0f, 0.0f,0.0f, 0.0f,0.0f, 0.4f,0.75f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 3.0f },
  { "reactor_pulse", 100.0f,280.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.3f,0,0,0}, 0.0f,0.0f, 6.0f,0.12f, 0.1f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.05f,0.85f, 0.0f,0.0f, 1.5f,8.0f,0.35f, 0.0f,0.0f, 0.0f },
  { "heartbeat_core", 90.0f,180.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.25f,0,0,0}, 0.0f,0.0f, 5.0f,0.05f, 0.08f,0.75f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 0.0f,0.0f, 1.0f,4.5f,0.15f, 0.0f,0.0f, 0.0f },
  { "grav_drive", 55.0f,150.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.4f,0,0,0}, 1.5f,0.015f, 4.0f,0.03f, 0.16f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.15f,0.9f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 1.0f,6.0f, 0.0f },
  { "booster_rocket", 80.0f,240.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.45f,0.2f,0,0}, 3.5f,0.02f, 5.5f,0.18f, 0.1f,0.95f, 0.0f,0.0f, 0.0f,0.0f, 0.45f,0.7f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 1.8f },
  { "turbo_charge", 150.0f,450.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.3f,0,0,0}, 6.0f,0.015f, 6.5f,0.2f, 0.09f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.2f,0.65f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 1.0f,4.0f, 0.0f },
  { "pulse_cannon", 140.0f,320.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.35f,0,0,0}, 0.0f,0.0f, 7.0f,0.2f, 0.08f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.1f,0.7f, 0.0f,0.0f, 3.0f,16.0f,0.1f, 0.0f,0.0f, 0.0f },
  { "static_thrust", 90.0f,240.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.4f,0,0,0}, 2.0f,0.02f, 4.0f,0.05f, 0.1f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.3f,0.8f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 2.0f,8.0f, 0.0f },
  { "overdrive_core", 100.0f,260.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.5f,0.4f,0,0}, 3.0f,0.02f, 5.0f,0.1f, 0.12f,0.9f, 0.0f,0.0f, 0.0f,0.0f, 0.1f,0.75f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 0.0f,0.0f, 3.5f },
  { "ion_thruster", 160.0f,380.0f, 2, {1.0f,2.0f,0,0,0}, {1.0f,0.25f,0,0,0}, 4.5f,0.01f, 6.0f,0.18f, 0.1f,0.8f, 0.0f,0.0f, 0.0f,0.0f, 0.08f,0.7f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 1.0f,3.0f, 0.0f },
  { "shockwave_burst", 75.0f,230.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.45f,0.3f,0,0}, 2.5f,0.02f, 5.0f,0.15f, 0.1f,0.95f, 0.0f,0.0f, 0.0f,0.0f, 0.35f,0.72f, 0.0f,0.0f, 0.0f,0.0f,0.0f, 1.0f,5.0f, 2.0f },
  { "resonance_chug", 110.0f,270.0f, 3, {1.0f,2.0f,3.0f,0,0}, {1.0f,0.4f,0.2f,0,0}, 1.0f,0.01f, 5.0f,0.1f, 0.11f,0.85f, 0.0f,0.0f, 0.0f,0.0f, 0.12f,0.8f, 0.0f,0.0f, 2.5f,11.0f,0.3f, 0.0f,0.0f, 0.0f },
};


// =============================================================================
// AUDIO ENGINE — called once every SAMPLE_PERIOD_US (62µs = 16kHz)
// Non-blocking: bump sound plays over the top of the speed loop.
// =============================================================================

#if HAS_PCM_AUDIO

static inline void output_sample(int16_t s) {
  // Map signed 16-bit (−32768..32767) → unsigned 8-bit PWM duty (0..255)
  analogWrite(SPEAKER_PIN, (uint8_t)((s + 32768) >> 8));
}

// Renders one sample of the given voice preset. Ported directly from
// simulate_hum_variants.py/simulate_engine_variants.py's render() —
// same math, same order of operations, just phase-accumulator-based LFOs
// instead of the Python demo's absolute-time sin(2*pi*f*t) (correct for a
// device that runs for hours, not just a 23s render).
static int16_t synth_tick(const VoicePreset* v) {
  const float VOICE_TAU = 6.28318530718f;
  const float SR = (float)AUDIO_SAMPLE_RATE_HZ;

  // Grain: sample-and-hold downsampling -- only recompute the waveform
  // every N samples, holding the value in between (deliberate digital
  // chop/aliasing for the grittier engine voices).
  bool need_new = true;
  if (v->grain_max > 0.0f) {
    if (voice_hold_counter > 0) {
      need_new = false;
      voice_hold_counter--;
    } else {
      float gmin = v->grain_min > 0.0f ? v->grain_min : 1.0f;
      float hold = v->grain_max - (v->grain_max - gmin) * speed_norm;
      voice_hold_len = (uint32_t)hold;
      if (voice_hold_len < 1) voice_hold_len = 1;
      voice_hold_counter = voice_hold_len - 1;
    }
  }

  if (need_new) {
    float vibrato = 1.0f;
    if (v->vibrato_hz > 0.0f) {
      voice_vibrato_phase += v->vibrato_hz / SR;
      voice_vibrato_phase -= (float)(long)voice_vibrato_phase;
      vibrato = 1.0f + v->vibrato_depth * sinf(VOICE_TAU * voice_vibrato_phase);
    }

    float freq = (v->f_min + (v->f_max - v->f_min) * speed_norm) * vibrato;

    voice_phase += VOICE_TAU * freq / SR * (float)voice_hold_len;
    if (voice_phase > VOICE_TAU) voice_phase -= VOICE_TAU * (float)(long)(voice_phase / VOICE_TAU);

    float sample = 0.0f;
    float norm   = 0.0f;
    for (uint8_t h = 0; h < v->harmonic_count; h++) {
      sample += v->harmonic_amp[h] * sinf(voice_phase * v->harmonic_n[h]);
      norm   += v->harmonic_amp[h];
    }

    if (v->shimmer_max_amp > 0.0f) {
      float shimmer_amp = v->shimmer_max_amp * speed_norm * speed_norm;
      sample += shimmer_amp * sinf(voice_phase * v->shimmer_ratio);
      norm   += v->shimmer_max_amp;
    }

    if (v->detune_amp > 0.0f) {
      float detune_ratio = powf(2.0f, v->detune_cents / 1200.0f);
      voice_phase_detune += VOICE_TAU * freq * detune_ratio / SR * (float)voice_hold_len;
      if (voice_phase_detune > VOICE_TAU) voice_phase_detune -= VOICE_TAU * (float)(long)(voice_phase_detune / VOICE_TAU);
      sample += v->detune_amp * sinf(voice_phase_detune);
      norm   += v->detune_amp;
    }

    if (v->sub_bass_amp > 0.0f) {
      voice_phase_sub += VOICE_TAU * (freq / v->sub_bass_divisor) / SR * (float)voice_hold_len;
      if (voice_phase_sub > VOICE_TAU) voice_phase_sub -= VOICE_TAU * (float)(long)(voice_phase_sub / VOICE_TAU);
      sample += v->sub_bass_amp * sinf(voice_phase_sub);
      norm   += v->sub_bass_amp;
    }

    if (v->noise_amp > 0.0f) {
      float white = ((float)(random(0, 2001)) / 1000.0f) - 1.0f;  // -1..1
      voice_noise_state = voice_noise_state * v->noise_filter_coef + white * (1.0f - v->noise_filter_coef);
      sample += v->noise_amp * voice_noise_state * (0.4f + 0.6f * speed_norm);
    }

    if (norm > 0.0f) sample /= norm;

    if (v->drive > 0.0f) {
      sample = tanhf(sample * (1.0f + v->drive * speed_norm * 2.0f));
    }

    voice_held_sample = sample;
  }

  float amp = v->idle_amp + (v->max_amp - v->idle_amp) * speed_norm;

  if (v->tremolo_hz > 0.0f) {
    voice_tremolo_phase += v->tremolo_hz / SR;
    voice_tremolo_phase -= (float)(long)voice_tremolo_phase;
    amp *= 1.0f - v->tremolo_depth * (0.5f + 0.5f * sinf(VOICE_TAU * voice_tremolo_phase));
  }

  if (v->chug_hz_max > 0.0f) {
    float chug_hz = v->chug_hz_min + (v->chug_hz_max - v->chug_hz_min) * speed_norm;
    voice_chug_phase += chug_hz / SR;
    voice_chug_phase -= (float)(long)voice_chug_phase;
    float env = expf(-8.0f * voice_chug_phase);
    amp *= (v->chug_floor + (1.0f - v->chug_floor) * env);
  }

  float out = voice_held_sample * amp;
  if (out > 1.0f) out = 1.0f;
  if (out < -1.0f) out = -1.0f;
  return (int16_t)(out * 32767.0f);
}

static void audio_tick() {
  // Bump sound takes priority — play it if active. If the active sound
  // slot is a custom slot (0x02-0x04) and that slot has an uploaded clip
  // (see AUDIO TRANSFER below), play that instead of the baked-in
  // AUDIO_BUMP -- the one PCM-triggered event in this system, so it's
  // the natural fit for a short (<=2s) user-uploaded clip.
  if (bump_pos >= 0.0f) {
    const int16_t* samples = AUDIO_BUMP;
    uint32_t len = AUDIO_BUMP_LEN;
    if (g_active_sound_slot >= 0x02 && g_active_sound_slot == g_custom_clip_slot && g_custom_clip_bytes > 0) {
      samples = g_custom_clip_buffer;
      len = g_custom_clip_bytes / 2;
    }
    uint32_t idx = (uint32_t)bump_pos;
    if (idx < len) {
      output_sample(samples[idx]);
      bump_pos += bump_pitch;
      return;
    } else {
      bump_pos = -1.0f;  // bump finished, fall through to the movement sound
    }
  }

  // Movement sound — voice 0 is the free click-tier engine (PCM,
  // unchanged from earlier tonight); voices 1+ are real-time synthesized
  // (see VOICE_TABLE, synth_tick() above) and gated by
  // g_unlocked_voices_bitmap via ble_active_voice_write_callback().
  if (g_active_voice == 0) {
    if (tick_pos >= 0.0f) {
      const int16_t* samples = AUDIO_CLICK_TIER_TABLE[current_tick_tier];
      uint32_t len = AUDIO_CLICK_TIER_LEN_TABLE[current_tick_tier];
      uint32_t idx = (uint32_t)tick_pos;
      if (idx < len) {
        output_sample(samples[idx]);
        tick_pos += 1.0f;  // native pitch -- loudness alone carries intensity
        return;
      } else {
        tick_pos = -1.0f;
      }
    }
    analogWrite(SPEAKER_PIN, 128);  // mid-point = silence for PWM audio
  } else if (in_motion) {
    output_sample(synth_tick(&VOICE_TABLE[g_active_voice]));
  } else {
    analogWrite(SPEAKER_PIN, 128);
  }
}

#else

// Fallback when no PCM samples loaded — simple square wave drone
static void audio_tick() {
  if (in_motion) {
    uint32_t freq    = (uint32_t)(300 + speed_norm * 500);
    uint32_t half_us = 500000UL / freq;
    digitalWrite(SPEAKER_PIN, HIGH); delayMicroseconds(half_us);
    digitalWrite(SPEAKER_PIN, LOW);  delayMicroseconds(half_us);
  } else {
    digitalWrite(SPEAKER_PIN, LOW);
  }
}

#endif


// =============================================================================
// IMU UPDATE — called at 50Hz to refresh speed/bump state
// =============================================================================
static void imu_update() {
  float ax = imu.readFloatAccelX();
  float ay = imu.readFloatAccelY();
  float az = imu.readFloatAccelZ();
  float g  = sqrt(ax*ax + ay*ay + az*az);

  // Slow DC baseline (only moves if sustained force changes, ignores bumps)
  g_smooth = g_smooth * (1.0f - SPEED_EMA_ALPHA) + g * SPEED_EMA_ALPHA;

  // Vibration = AC component energy (deviation from baseline, squared and smoothed)
  float dev = g - g_smooth;
  vib_ema   = vib_ema * (1.0f - VIB_EMA_ALPHA) + (dev * dev) * VIB_EMA_ALPHA;
  vib_rms   = sqrt(vib_ema);

  // Dynamic bump threshold: rises with road roughness so bumpy roads
  // don't trigger on every pebble — only genuine big hits get through.
  float dynamic_threshold = BUMP_BASE + vib_rms * BUMP_VIB_SCALE;
  bool  bump = (g - g_smooth) > dynamic_threshold;

  // Speed level 0–1 from vibration RMS
  speed_norm = constrain((vib_rms - VIB_THRESHOLD) / (VIB_FULL - VIB_THRESHOLD), 0.0f, 1.0f);
  in_motion  = (vib_rms > VIB_THRESHOLD);

  // Update audio pitch from speed
  loop_pitch = PITCH_MIN + (PITCH_MAX - PITCH_MIN) * speed_norm;

  // Movement click rate — faster ticks at higher intensity, same
  // interpolation shape as loop_pitch above.
  tick_period_ms = TICK_PERIOD_MAX_MS - (TICK_PERIOD_MAX_MS - TICK_PERIOD_MIN_MS) * speed_norm;

  // Trigger bump sound — dynamic threshold + cooldown prevents machine-gunning
  uint32_t now_ms = millis();
  if (bump && bump_pos < 0.0f && (now_ms - last_bump_ms) > BUMP_COOLDOWN_MS) {
    bump_pos      = 0.0f;
    bump_pitch    = constrain((g - g_smooth) * 2.0f, 0.8f, 2.5f);
    last_bump_ms  = now_ms;
  }

  // Trigger the next movement click, tier chosen from current intensity.
  if (in_motion && tick_pos < 0.0f && now_ms >= next_tick_due_ms) {
    current_tick_tier = (uint32_t)(speed_norm * (AUDIO_CLICK_TIER_COUNT - 1) + 0.5f);
    tick_pos = 0.0f;
    next_tick_due_ms = now_ms + (uint32_t)tick_period_ms;
  }

  // LED: flash on bump, blink faster with speed, off at rest
  if (bump) {
    digitalWrite(LED_RED, LOW);
  } else if (in_motion) {
    uint32_t period = (uint32_t)(800 - speed_norm * 600);
    digitalWrite(LED_RED, (millis() % period < 80) ? LOW : HIGH);
  } else {
    digitalWrite(LED_RED, HIGH);
  }
}


// =============================================================================
// PERSISTENT STORAGE — settings + custom audio clip, internal flash
// (Adafruit_LittleFS / InternalFS). Everything here is RAM-only until
// persist_settings() or a successful transfer writes it out, and is
// loaded back by load_settings() once at boot.
// =============================================================================

#pragma pack(push, 1)
typedef struct {
  uint8_t  version;
  uint8_t  active_voice;
  uint64_t unlocked_voices_bitmap;
  uint8_t  custom_clip_slot;    // 0 = none stored
  uint32_t custom_clip_bytes;   // 0 = none stored
} persisted_settings_v1_t;
#pragma pack(pop)

static void persist_settings() {
  persisted_settings_v1_t s;
  s.version                = SETTINGS_VERSION;
  s.active_voice           = g_active_voice;
  s.unlocked_voices_bitmap = g_unlocked_voices_bitmap;
  s.custom_clip_slot       = g_custom_clip_slot;
  s.custom_clip_bytes      = g_custom_clip_bytes;

  // InternalFS only exposes one open file at a time (see
  // Adafruit_LittleFS::open()'s doc comment) -- this File is local and
  // closed before returning, so it never conflicts with g_transfer_file,
  // which is only ever open mid-transfer (BLE stack task, serialized
  // with this by the same single-threaded loop()/callback model).
  File f(InternalFS);
  if (!f.open(SETTINGS_PATH, FILE_O_WRITE)) {
    Serial.println("[fs] persist_settings: open failed");
    return;
  }
  f.write((uint8_t*)&s, sizeof(s));
  f.close();
}

static void load_settings() {
  File f(InternalFS);
  if (!f.open(SETTINGS_PATH, FILE_O_READ)) return;  // no file yet -- keep compiled-in defaults

  persisted_settings_v1_t s;
  uint32_t n = f.read((uint8_t*)&s, sizeof(s));
  f.close();
  if (n != sizeof(s) || s.version != SETTINGS_VERSION) {
    Serial.println("[fs] load_settings: missing/old-version file, keeping defaults");
    return;
  }

  if (s.active_voice < VOICE_COUNT) g_active_voice = s.active_voice;
  // Defense in depth against a corrupt/malicious bitmap on disk, same as
  // ble_voice_entitlements_write_callback() already does for the BLE path.
  g_unlocked_voices_bitmap = s.unlocked_voices_bitmap | VOICE_DEFAULT_UNLOCKED_BITMAP;

  if (s.custom_clip_slot >= 0x02 && s.custom_clip_slot <= 0x04 &&
      s.custom_clip_bytes > 0 && s.custom_clip_bytes <= CUSTOM_CLIP_MAX_BYTES) {
    File clip(InternalFS);
    if (clip.open(CUSTOM_CLIP_PATH, FILE_O_READ)) {
      uint32_t got = clip.read((uint8_t*)g_custom_clip_buffer, s.custom_clip_bytes);
      clip.close();
      if (got == s.custom_clip_bytes) {
        g_custom_clip_slot  = s.custom_clip_slot;
        g_custom_clip_bytes = s.custom_clip_bytes;
      } else {
        Serial.println("[fs] load_settings: custom clip file size mismatch, discarding");
      }
    }
  }

  Serial.print("[fs] load_settings: voice="); Serial.print(g_active_voice);
  Serial.print(" customClipBytes="); Serial.println(g_custom_clip_bytes);
}

// One-time boot check: can this board's internal flash filesystem
// actually hold and correctly round-trip a full-size (CUSTOM_CLIP_MAX_BYTES)
// clip? The real capacity of InternalFS's reserved region for this board/
// bootloader combination wasn't confirmed ahead of time, so this is
// checked empirically instead of assumed -- beginUpload() refuses new
// transfers if this comes back false. Writes in small chunks (matching
// the real BLE chunk size) rather than one big buffer, both to avoid a
// large stack allocation and to exercise the same write pattern a real
// transfer uses.
static bool audio_storage_selftest() {
  uint8_t chunk[256];
  for (uint16_t i = 0; i < sizeof(chunk); i++) chunk[i] = (uint8_t)(i ^ 0xA5);

  InternalFS.remove(SELFTEST_PATH);
  File wf(InternalFS);
  if (!wf.open(SELFTEST_PATH, FILE_O_WRITE)) {
    Serial.println("[fs] selftest: couldn't open for write");
    return false;
  }
  uint32_t written = 0;
  while (written < CUSTOM_CLIP_MAX_BYTES) {
    uint32_t n = wf.write(chunk, sizeof(chunk));
    written += n;
    if (n != sizeof(chunk)) break;  // out of space
  }
  wf.close();

  bool ok = (written == CUSTOM_CLIP_MAX_BYTES);
  if (ok) {
    File rf(InternalFS);
    ok = rf.open(SELFTEST_PATH, FILE_O_READ);
    uint32_t checked = 0;
    while (ok && checked < CUSTOM_CLIP_MAX_BYTES) {
      uint8_t readback[256];
      uint32_t n = rf.read(readback, sizeof(readback));
      ok = (n == sizeof(readback)) && (memcmp(readback, chunk, sizeof(readback)) == 0);
      checked += n;
    }
    if (rf) rf.close();
  }
  InternalFS.remove(SELFTEST_PATH);

  Serial.print("[fs] selftest: wrote/verified ");
  Serial.print(written);
  Serial.print(" of ");
  Serial.print(CUSTOM_CLIP_MAX_BYTES);
  Serial.println(ok ? " bytes OK" : " bytes -- FAILED, custom clip uploads will be refused");
  return ok;
}


// =============================================================================
// BLUETOOTH LE — Power Core custom GATT service
//
// Minimum service per PLANNING/IMPLEMENTATION_PLAN.md Phase 2: advertise,
// Device Info (read), Live Status (notify), Active Sound Slot (read/write).
// Encounter events and real battery/speed sensing are still out of scope
// here — see the header comment above and the phase plan. Audio transfer
// (below) is now implemented, right-sized to internal-flash capacity; see
// CUSTOM_CLIP_MAX_BYTES's comment for what's deliberately not attempted yet.
//
// Turning BLE on at all lets the SoftDevice's higher-priority FreeRTOS
// task preempt loop()'s low-priority task — there's no in-sketch fix for
// that, it's how the framework schedules things. The real test for this
// feature isn't "does it compile", it's "does the 16kHz audio tick still
// sound clean with a central connected and Live Status notifying at 4Hz".
// =============================================================================

static uint64_t read_factory_serial() {
  // Factory-unique nRF52840 ID — the same source KnownDevice.swift's doc
  // comment on the app side already assumes.
  return ((uint64_t)NRF_FICR->DEVICEID[1] << 32) | NRF_FICR->DEVICEID[0];
}

static void ble_populate_device_info() {
  extern uint32_t __etext;  // linker-provided end-of-.text symbol

  powercore_device_info_v1_t info;
  info.serial_id_le         = read_factory_serial();
  info.model_type           = POWERCORE_MODEL_TYPE;
  info.firmware_major       = FW_VERSION_MAJOR;
  info.firmware_minor       = FW_VERSION_MINOR;
  // Best-effort: app .text+.rodata size from FLASH origin (see the S140
  // linker script). Excludes the .data init copy — deliberately
  // approximate, per the protocol doc's own allowance for this field.
  info.flash_used_bytes_le  = (uint32_t)&__etext - 0x27000UL;
  info.flash_total_bytes_le = POWERCORE_FLASH_TOTAL_BYTES;
  info.reserved             = 0;

  // Set once at boot, not per-connect — the GATT attribute table persists
  // this value across connects/disconnects on its own.
  ble_device_info.write((uint8_t*)&info, sizeof(info));
}

static void ble_active_sound_write_callback(uint16_t conn_hdl, BLECharacteristic* chr, uint8_t* data, uint16_t len) {
  (void)conn_hdl;
  (void)chr;
  if (len != 1 || data[0] > 0x04) return;  // ignore malformed/out-of-range writes
  g_active_sound_slot = data[0];
  // Storage only — see the comment on g_active_sound_slot's declaration.
  // The SoftDevice already persisted data[0] into the attribute table
  // before this callback fired, so a subsequent GATT read already
  // reflects it; no chr->write() needed here.
}

static void ble_active_voice_write_callback(uint16_t conn_hdl, BLECharacteristic* chr, uint8_t* data, uint16_t len) {
  (void)conn_hdl;
  (void)chr;
  if (len != 1 || data[0] >= VOICE_COUNT) return;
  if (!(g_unlocked_voices_bitmap & (1ULL << data[0]))) return;  // locked -- reject, keep current voice
  g_active_voice = data[0];
  // Reset oscillator phases so switching voices mid-waveform doesn't
  // carry over a stale phase from a very different frequency/character.
  voice_phase = voice_phase_detune = voice_phase_sub = 0.0f;
  voice_vibrato_phase = voice_tremolo_phase = voice_chug_phase = 0.0f;
  voice_noise_state = voice_held_sample = 0.0f;
  voice_hold_counter = 0;
  voice_hold_len = 1;
  persist_settings();  // survive a power cycle instead of resetting to voice 0
}

static void ble_voice_entitlements_write_callback(uint16_t conn_hdl, BLECharacteristic* chr, uint8_t* data, uint16_t len) {
  (void)conn_hdl;
  (void)chr;
  if (len != 8) return;
  uint64_t bitmap = 0;
  for (int i = 0; i < 8; i++) bitmap |= ((uint64_t)data[i]) << (8 * i);
  // Always keep the free voices unlocked regardless of what the phone
  // sends -- defense in depth against a malformed/partial sync leaving
  // the toy with nothing playable.
  g_unlocked_voices_bitmap = bitmap | VOICE_DEFAULT_UNLOCKED_BITMAP;
  persist_settings();  // survive a power cycle instead of reverting to defaults
}

// =============================================================================
// AUDIO TRANSFER — app -> device custom clip upload. Protocol mirrors
// BLEManager.swift's uploadAudio()/sendNextChunk()/cancelUpload() exactly:
//   transfer_control write  [0x01=beginUpload][slotID][totalSamples LE u32]
//   audio_chunk write(s)    raw PCM bytes, strictly in order
//   transfer_control write  [0x02=endUpload]           (or [0x03]=cancel)
//   transfer_control notify [0x11=complete][slotID][crc32 LE=0, unused today]
//                        or [0x12=error][code]
// See BLEConstants.swift's TransferCommand enum for the opcode values --
// note its doc comment claims beginUpload also carries a pitchClass byte;
// the actual Swift implementation (uploadAudio()) does not send one, and
// this firmware matches the real 6-byte payload it sends, not the comment.
// =============================================================================

static void transfer_send_error(uint8_t code) {
  uint8_t payload[2] = { 0x12, code };
  ble_transfer_control.notify(payload, sizeof(payload));
}

static void transfer_send_complete(uint8_t slot) {
  // crc32 left as 0 -- BLEManager.swift's handleTransferNotification()
  // only reads data.first for .complete today, so this is wired for a
  // future integrity check rather than load-bearing right now.
  uint8_t payload[6] = { 0x11, slot, 0, 0, 0, 0 };
  ble_transfer_control.notify(payload, sizeof(payload));
}

static void transfer_abort(bool remove_partial_file) {
  if (g_transfer_file) g_transfer_file.close();
  if (remove_partial_file) InternalFS.remove(CUSTOM_CLIP_PATH);
  g_transfer_active = false;
}

static void ble_transfer_control_write_callback(uint16_t conn_hdl, BLECharacteristic* chr, uint8_t* data, uint16_t len) {
  (void)conn_hdl;
  (void)chr;
  if (len < 1) return;
  uint8_t opcode = data[0];

  if (opcode == 0x01) {  // beginUpload: [opcode][slotID][totalSamples LE u32]
    if (len != 6) { transfer_send_error(1); return; }
    if (!g_storage_ok) { transfer_send_error(7); return; }  // selftest failed at boot

    uint8_t slot = data[1];
    // custom1/custom2/custom3 only -- bump(0x00)/speedLoop(0x01) are the
    // baked-in PCM samples (audio_samples.h), not user-writable.
    if (slot < 0x02 || slot > 0x04) { transfer_send_error(2); return; }

    uint32_t totalSamples = (uint32_t)data[2] | ((uint32_t)data[3] << 8) |
                             ((uint32_t)data[4] << 16) | ((uint32_t)data[5] << 24);
    uint32_t totalBytes = totalSamples * 2UL;  // Int16 PCM = 2 bytes/sample
    if (totalBytes == 0 || totalBytes > CUSTOM_CLIP_MAX_BYTES) { transfer_send_error(3); return; }

    if (g_transfer_active) transfer_abort(true);  // a stale begin with no end/cancel -- start clean

    InternalFS.remove(CUSTOM_CLIP_PATH);
    if (!g_transfer_file.open(CUSTOM_CLIP_PATH, FILE_O_WRITE)) { transfer_send_error(4); return; }

    g_transfer_active      = true;
    g_transfer_slot        = slot;
    g_transfer_total_bytes = totalBytes;
    g_transfer_received    = 0;

  } else if (opcode == 0x02) {  // endUpload
    if (!g_transfer_active) return;
    g_transfer_file.close();

    if (g_transfer_received != g_transfer_total_bytes) {
      transfer_send_error(5);
      InternalFS.remove(CUSTOM_CLIP_PATH);
      g_transfer_active = false;
      return;
    }

    g_custom_clip_slot  = g_transfer_slot;
    g_custom_clip_bytes = g_transfer_total_bytes;
    // Load straight back into the RAM playback buffer rather than waiting
    // for a reboot -- the file was just written, so this read is small
    // and makes the clip audible immediately.
    File clip(InternalFS);
    if (clip.open(CUSTOM_CLIP_PATH, FILE_O_READ)) {
      uint32_t got = clip.read((uint8_t*)g_custom_clip_buffer, g_custom_clip_bytes);
      clip.close();
      if (got != g_custom_clip_bytes) {
        transfer_send_error(6);
        g_custom_clip_bytes = 0;
        g_transfer_active = false;
        return;
      }
    }
    persist_settings();
    transfer_send_complete(g_transfer_slot);
    g_transfer_active = false;

  } else if (opcode == 0x03) {  // cancelUpload
    if (g_transfer_active) transfer_abort(true);
  }
}

static void ble_audio_chunk_write_callback(uint16_t conn_hdl, BLECharacteristic* chr, uint8_t* data, uint16_t len) {
  (void)conn_hdl;
  (void)chr;
  if (!g_transfer_active || len == 0) return;

  if (g_transfer_received + len > g_transfer_total_bytes) {
    // Sender is writing past what beginUpload declared -- reject rather
    // than overrunning the cap.
    transfer_send_error(6);
    transfer_abort(true);
    return;
  }

  g_transfer_file.write(data, len);
  g_transfer_received += len;
}

static void ble_connect_callback(uint16_t conn_hdl) {
  (void)conn_hdl;
  // No per-connection app state to reset — Live Status simply starts
  // flowing to this connection on the next ble_status_tick().
}

static void ble_disconnect_callback(uint16_t conn_hdl, uint8_t reason) {
  (void)conn_hdl;
  (void)reason;
  // Advertising auto-restarts via restartOnDisconnect(true) in ble_setup().
  // g_active_sound_slot intentionally persists across disconnect — it's a
  // device-level choice, not per-connection state (it does reset on power
  // loss, since it's RAM-only).
}

static void ble_status_tick() {
  if (!Bluefruit.connected()) return;

  powercore_live_status_v1_t status;
  status.protocol_version = POWERCORE_PROTOCOL_VERSION;

  // PLACEHOLDER — no VBAT/battery-sense pin exists on this board variant
  // (confirmed against the Seeed_XIAO_nRF52840_Sense variant.h: only
  // PIN_LED_CHG and PIN_IMU_POWER are defined). Not a real reading; needs
  // hardware investigation (external divider onto a spare analog pin)
  // before this means anything.
  status.battery_percent = 100;

  uint8_t flags = 0;
  if (in_motion)        flags |= POWERCORE_FLAG_IN_MOTION;
  if (bump_pos >= 0.0f) flags |= POWERCORE_FLAG_IMPACT_CANDIDATE;
  // POWERCORE_FLAG_NIGHT_LIGHTING / POWERCORE_FLAG_NEARBY_CORE: no
  // corresponding firmware capability exists yet (lighting feature /
  // Core-to-Core scanning are later phases) — always 0 here.
  status.flags    = flags;
  status.reserved = 0;

  // Motion-intensity proxy, NOT validated true speed — the protocol doc
  // explicitly allows this until a real speed source (wheel sensor/GPS)
  // exists; see PLANNING/IMPLEMENTATION_PLAN.md Phase 3.
  status.speed_deci_kph_le      = (uint16_t)(speed_norm * 300.0f);
  status.motion_magnitude_mg_le = (uint16_t)(vib_rms * 1000.0f);
  // PLACEHOLDER — no Core-to-Core resonance detection yet (later phase).
  status.resonance_strength     = 0;
  status.active_sound_slot      = g_active_sound_slot;
  status.sequence_le            = g_status_sequence++;

  ble_live_status.notify((uint8_t*)&status, sizeof(status));
}

static void ble_setup() {
  bool beginOk = Bluefruit.begin();
  Serial.print("[ble] Bluefruit.begin() returned ");
  Serial.println(beginOk ? "true" : "false");

  Bluefruit.setName("Power Core");
  Bluefruit.Periph.setConnectCallback(ble_connect_callback);
  Bluefruit.Periph.setDisconnectCallback(ble_disconnect_callback);

  // Note: a BLECharacteristic's begin() attaches to whichever BLEService
  // was *most recently* begin()'d, not the one it was constructed
  // against — so the service's begin() must come first, and every
  // characteristic for it must begin() consecutively with nothing else's
  // begin() interleaved.
  err_t svcErr = ble_powercore_svc.begin();
  Serial.print("[ble] service.begin() err_t = ");
  Serial.println(svcErr);

  ble_device_info.setProperties(CHR_PROPS_READ);
  ble_device_info.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
  ble_device_info.setFixedLen(sizeof(powercore_device_info_v1_t));
  err_t diErr = ble_device_info.begin();
  Serial.print("[ble] device_info.begin() err_t = ");
  Serial.println(diErr);
  ble_populate_device_info();

  ble_live_status.setProperties(CHR_PROPS_NOTIFY);
  ble_live_status.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
  ble_live_status.setFixedLen(sizeof(powercore_live_status_v1_t));
  err_t lsErr = ble_live_status.begin();
  Serial.print("[ble] live_status.begin() err_t = ");
  Serial.println(lsErr);

  ble_active_sound.setProperties(CHR_PROPS_READ | CHR_PROPS_WRITE);
  ble_active_sound.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  ble_active_sound.setFixedLen(1);
  ble_active_sound.setWriteCallback(ble_active_sound_write_callback);
  err_t asErr = ble_active_sound.begin();
  Serial.print("[ble] active_sound.begin() err_t = ");
  Serial.println(asErr);
  ble_active_sound.write8(g_active_sound_slot);

  ble_active_voice.setProperties(CHR_PROPS_READ | CHR_PROPS_WRITE);
  ble_active_voice.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  ble_active_voice.setFixedLen(1);
  ble_active_voice.setWriteCallback(ble_active_voice_write_callback);
  err_t avErr = ble_active_voice.begin();
  Serial.print("[ble] active_voice.begin() err_t = ");
  Serial.println(avErr);
  ble_active_voice.write8(g_active_voice);

  ble_voice_entitlements.setProperties(CHR_PROPS_WRITE);
  ble_voice_entitlements.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  ble_voice_entitlements.setFixedLen(8);
  ble_voice_entitlements.setWriteCallback(ble_voice_entitlements_write_callback);
  err_t veErr = ble_voice_entitlements.begin();
  Serial.print("[ble] voice_entitlements.begin() err_t = ");
  Serial.println(veErr);

  // Variable-length, not fixed -- chunk payloads vary up to the app's
  // negotiated size (180 bytes by default, see BLEConstants.swift's
  // defaultChunkSize), and transfer_control carries anywhere from a
  // 1-byte opcode (cancelUpload) up to the 6-byte beginUpload/complete
  // payloads. 244 covers the largest ATT MTU this project has seen in
  // practice with headroom.
  ble_audio_chunk.setProperties(CHR_PROPS_WRITE);
  ble_audio_chunk.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  ble_audio_chunk.setMaxLen(244);
  ble_audio_chunk.setWriteCallback(ble_audio_chunk_write_callback);
  err_t acErr = ble_audio_chunk.begin();
  Serial.print("[ble] audio_chunk.begin() err_t = ");
  Serial.println(acErr);

  ble_transfer_control.setProperties(CHR_PROPS_WRITE | CHR_PROPS_NOTIFY);
  ble_transfer_control.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  ble_transfer_control.setMaxLen(6);
  ble_transfer_control.setWriteCallback(ble_transfer_control_write_callback);
  err_t tcErr = ble_transfer_control.begin();
  Serial.print("[ble] transfer_control.begin() err_t = ");
  Serial.println(tcErr);

  // The primary advertising packet is capped at 31 bytes (legacy BLE). A
  // 128-bit service UUID alone is 18 bytes on the wire (16-byte UUID +
  // 2-byte AD header) -- adding the device name on top of that, as every
  // *16-bit*-UUID Bluefruit example does, doesn't fit. Every Bluefruit
  // example that advertises a 128-bit UUID puts the name in the separate
  // scan-response packet instead (also 31 bytes, its own budget) -- same
  // fix here.
  Bluefruit.Advertising.addService(ble_powercore_svc);
  Bluefruit.ScanResponse.addName();
  Bluefruit.Advertising.restartOnDisconnect(true);
  Bluefruit.Advertising.setInterval(32, 244);  // in units of 0.625ms
  Bluefruit.Advertising.setFastTimeout(30);    // seconds in fast mode
  Serial.println("[ble] starting advertising...");
  bool advOk = Bluefruit.Advertising.start(0); // 0 = advertise until connected
  Serial.print("[ble] Advertising.start() returned ");
  Serial.println(advOk ? "true" : "false");
  Serial.print("[ble] isRunning() = ");
  Serial.println(Bluefruit.Advertising.isRunning() ? "true" : "false");
}


// =============================================================================
// WATCHDOG — raw NRF_WDT registers rather than the nrfx_wdt driver, since
// whether that driver is actually compiled into this particular build
// wasn't confirmed (it's conditionally compiled based on config this
// project doesn't set) and an undefined-reference link error is a worse
// failure mode to discover than just talking to the (always-present)
// peripheral registers directly. WDT is independent of the SoftDevice --
// safe to run alongside BLE. Once started it cannot be stopped or
// reconfigured (Nordic silicon behavior, not a firmware limitation) --
// only feed it going forward.
// =============================================================================
static void watchdog_start() {
  NRF_WDT->CONFIG   = (WDT_CONFIG_SLEEP_Run << WDT_CONFIG_SLEEP_Pos) |
                      (WDT_CONFIG_HALT_Pause << WDT_CONFIG_HALT_Pos);
  NRF_WDT->CRV      = (WATCHDOG_TIMEOUT_MS * 32768UL) / 1000UL;  // LFCLK ticks
  NRF_WDT->RREN    |= WDT_RREN_RR0_Msk;
  NRF_WDT->TASKS_START = 1;
}

static inline void watchdog_feed() {
  NRF_WDT->RR[0] = WDT_RR_RR_Reload;
}


// =============================================================================
// SETUP
// =============================================================================
void setup() {
  Serial.begin(115200);
  // Bounded wait for a host to actually open the port -- without this,
  // TinyUSB CDC output written before anyone's listening can just be
  // dropped. Bounded (not `while (!Serial)` forever) so a board with
  // nothing attached still boots normally.
  uint32_t waitStart = millis();
  while (!Serial && millis() - waitStart < 5000) delay(10);
  delay(200);
  Serial.println("\n[boot] setup() start");

  pinMode(LED_RED,     OUTPUT); digitalWrite(LED_RED,     HIGH);
  pinMode(SPEAKER_PIN, OUTPUT);
  analogWrite(SPEAKER_PIN, 128);  // PWM mid-point = silence

  pinMode(PIN_IMU_POWER, OUTPUT);
  digitalWrite(PIN_IMU_POWER, HIGH);
  delay(100);
  i2c_bus_recover();
  Wire.begin();

  int imuStatus = imu.begin();
  if (imuStatus != 0) {
    Serial.print("[boot] IMU FAILED, status="); Serial.println(imuStatus);
    Serial.println("[boot] entering blink-forever loop, BLE will never start");
    while (1) {
      digitalWrite(LED_RED, LOW);  delay(100);
      digitalWrite(LED_RED, HIGH); delay(100);
    }
  }

  // Startup jingle — plays first, unaffected by BLE bring-up below.
  playTone(523, 80);
  playTone(659, 80);
  playTone(784, 120);
  analogWrite(SPEAKER_PIN, 128);

  InternalFS.begin();
  g_storage_ok = audio_storage_selftest();
  load_settings();  // must run before ble_setup() so the initial GATT
                     // values it writes (active_voice, etc.) reflect what
                     // was actually persisted, not the compiled-in default

  ble_setup();

  // Started last -- only once IMU bring-up, storage, and BLE have all
  // completed does a hang become something worth auto-recovering from
  // rather than a real init failure to see logged over Serial.
  watchdog_start();

  Serial.println("[boot] setup() complete");
}


// True while audio_tick() actually has a sample to produce -- a bump or
// tick/voice playing. When this is false, audio_tick() does nothing but
// re-write the same PWM silence value, which the peripheral already holds
// without being refreshed -- both loop()'s busy-poll and the redundant
// analogWrite are pure waste in that state. See loop()'s comment below.
static inline bool audio_needs_tick() {
  if (bump_pos >= 0.0f) return true;
  if (g_active_voice == 0) return tick_pos >= 0.0f;
  return in_motion;
}

// =============================================================================
// MAIN LOOP
// Three independent timers, checked in this order so BLE work never
// delays the two above it within a single iteration:
//   • Audio tick    every 62µs   (16kHz) — tight timing, no I2C here
//   • IMU update    every 20ms   (50Hz)  — reads I2C, updates state
//   • BLE status    every 250ms/1s — Live Status notify, gated on connection
//
// This only busy-polls the 62us audio deadline while audio_needs_tick()
// is true. The rest of the time -- which for a toy that's powered on but
// parked is nearly all of it -- it drops into waitForEvent(), the
// standard Adafruit nRF52 low-power idle primitive (WFE, or the
// SoftDevice's sd_app_evt_wait() when the SoftDevice is enabled). Waking
// from that has enough jitter to be audible at a 16kHz sample rate, so
// this must never run while a sample could be due; it's safe here
// because the IMU (20ms) and BLE status (250ms-1s) cadences are far
// coarser than any realistic wake latency.
// =============================================================================
void loop() {
  static uint32_t next_audio_us  = 0;
  static uint32_t next_imu_us    = 0;
  static uint32_t next_status_ms = 0;

  watchdog_feed();

  uint32_t now = micros();

  if (audio_needs_tick()) {
    if ((int32_t)(now - next_audio_us) >= 0) {
      next_audio_us += SAMPLE_PERIOD_US;
      audio_tick();
    }
  } else {
    next_audio_us = now;  // don't let the schedule go stale while idle
  }

  if ((int32_t)(now - next_imu_us) >= 0) {
    next_imu_us += IMU_PERIOD_US;
    imu_update();
  }

  uint32_t now_ms = millis();
  if ((int32_t)(now_ms - next_status_ms) >= 0) {
    // 4Hz while riding (inside the protocol doc's 2-5Hz band), 1Hz idle
    // (inside its 0.2-1Hz band).
    uint32_t period_ms = in_motion ? 250UL : 1000UL;
    next_status_ms = now_ms + period_ms;
    ble_status_tick();
  }

  // Re-checked fresh (imu_update() above may have just started a bump or
  // tick) rather than reusing the value from the top of this iteration.
  if (!audio_needs_tick()) {
    waitForEvent();
  }
}
