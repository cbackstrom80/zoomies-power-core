// =============================================================================
// Zoomies Bike Noisemaker — v3: Properly timed PCM audio engine
// Board: Seeed XIAO nRF52840 Sense
// =============================================================================

#include <Arduino.h>
#include "LSM6DS3.h"
#include "Wire.h"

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

  // Speed loop — plays when in motion, silence when still
  if (in_motion) {
    uint32_t idx = (uint32_t)loop_pos % AUDIO_SPEED_LOOP_LEN;
    output_sample(AUDIO_SPEED_LOOP[idx]);
    loop_pos += loop_pitch;
    if (loop_pos >= AUDIO_SPEED_LOOP_LEN) loop_pos -= AUDIO_SPEED_LOOP_LEN;
  } else {
    analogWrite(SPEAKER_PIN, 128);  // mid-point = silence for PWM audio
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

  // Trigger bump sound — dynamic threshold + cooldown prevents machine-gunning
  uint32_t now_ms = millis();
  if (bump && bump_pos < 0.0f && (now_ms - last_bump_ms) > BUMP_COOLDOWN_MS) {
    bump_pos      = 0.0f;
    bump_pitch    = constrain((g - g_smooth) * 2.0f, 0.8f, 2.5f);
    last_bump_ms  = now_ms;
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
// SETUP
// =============================================================================
void setup() {
  pinMode(LED_RED,     OUTPUT); digitalWrite(LED_RED,     HIGH);
  pinMode(SPEAKER_PIN, OUTPUT);
  analogWrite(SPEAKER_PIN, 128);  // PWM mid-point = silence

  pinMode(PIN_IMU_POWER, OUTPUT);
  digitalWrite(PIN_IMU_POWER, HIGH);
  delay(100);
  i2c_bus_recover();
  Wire.begin();

  if (imu.begin() != 0) {
    while (1) {
      digitalWrite(LED_RED, LOW);  delay(100);
      digitalWrite(LED_RED, HIGH); delay(100);
    }
  }

  // Startup jingle
  playTone(523, 80);
  playTone(659, 80);
  playTone(784, 120);
  analogWrite(SPEAKER_PIN, 128);
}


// =============================================================================
// MAIN LOOP
// Two independent timers:
//   • Audio tick  every 62µs  (16kHz) — tight timing, no I2C here
//   • IMU update  every 20ms  (50Hz)  — reads I2C, updates state
// =============================================================================
void loop() {
  static uint32_t next_audio_us = 0;
  static uint32_t next_imu_us   = 0;

  uint32_t now = micros();

  if ((int32_t)(now - next_audio_us) >= 0) {
    next_audio_us += SAMPLE_PERIOD_US;
    audio_tick();
  }

  if ((int32_t)(now - next_imu_us) >= 0) {
    next_imu_us += IMU_PERIOD_US;
    imu_update();
  }
}
