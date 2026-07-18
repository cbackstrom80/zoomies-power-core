// =============================================================================
// Zoomies Bike Noisemaker — v3: Properly timed PCM audio engine
// Board: Seeed XIAO nRF52840 Sense
// =============================================================================

#include <Arduino.h>
#include <bluefruit.h>
#include "LSM6DS3.h"
#include "Wire.h"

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

// IMU is read at 50Hz (every 20ms). Audio runs at 16kHz independently.
#define IMU_PERIOD_US       20000UL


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

// BLE — Power Core custom GATT service (see FirmwareContract/).
BLEService        ble_powercore_svc = BLEService(POWERCORE_SERVICE_UUID);
BLECharacteristic ble_device_info   = BLECharacteristic(POWERCORE_DEVICE_INFO_UUID);
BLECharacteristic ble_live_status   = BLECharacteristic(POWERCORE_LIVE_STATUS_UUID);
BLECharacteristic ble_active_sound  = BLECharacteristic(POWERCORE_ACTIVE_SOUND_UUID);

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
// AUDIO ENGINE — called once every SAMPLE_PERIOD_US (62µs = 16kHz)
// Non-blocking: bump sound plays over the top of the speed loop.
// =============================================================================

#if HAS_PCM_AUDIO

static inline void output_sample(int16_t s) {
  // Map signed 16-bit (−32768..32767) → unsigned 8-bit PWM duty (0..255)
  analogWrite(SPEAKER_PIN, (uint8_t)((s + 32768) >> 8));
}

static void audio_tick() {
  // Bump sound takes priority — play it if active
  if (bump_pos >= 0.0f) {
    uint32_t idx = (uint32_t)bump_pos;
    if (idx < AUDIO_BUMP_LEN) {
      output_sample(AUDIO_BUMP[idx]);
      bump_pos += bump_pitch;
      return;
    } else {
      bump_pos = -1.0f;  // bump finished, fall through to speed loop
    }
  }

  // Movement click — a discrete tick at a rate/loudness set by speed_norm
  // in imu_update(), rather than the old continuous speed loop. Silence
  // between ticks and at rest, matching the source clips' own character
  // (short percussive transients, not a drone).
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
// BLUETOOTH LE — Power Core custom GATT service
//
// Minimum service per PLANNING/IMPLEMENTATION_PLAN.md Phase 2: advertise,
// Device Info (read), Live Status (notify), Active Sound Slot (read/write).
// Audio transfer, encounter events, and real battery/speed sensing are
// out of scope here — see the header comment above and the phase plan.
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

  ble_setup();
  Serial.println("[boot] setup() complete");
}


// =============================================================================
// MAIN LOOP
// Three independent timers, checked in this order so BLE work never
// delays the two above it within a single iteration:
//   • Audio tick    every 62µs   (16kHz) — tight timing, no I2C here
//   • IMU update    every 20ms   (50Hz)  — reads I2C, updates state
//   • BLE status    every 250ms/1s — Live Status notify, gated on connection
// =============================================================================
void loop() {
  static uint32_t next_audio_us  = 0;
  static uint32_t next_imu_us    = 0;
  static uint32_t next_status_ms = 0;

  uint32_t now = micros();

  if ((int32_t)(now - next_audio_us) >= 0) {
    next_audio_us += SAMPLE_PERIOD_US;
    audio_tick();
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
}
