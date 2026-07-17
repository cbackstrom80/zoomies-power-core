# Power Core Deep Implementation Plan

## Product thesis

Power Core should be evaluated as a connected collectible motion-toy platform, not merely a bicycle speaker. The strongest loop is:

```text
Discover a shard -> attach it -> ride to wake it -> earn energy ->
find another shard -> resonate -> unlock a mission -> collect another Core
```

The physical product creates the magic. The app preserves identity, progression, collection, and parent controls.

## What this build proves now

- The meteor narrative supports a coherent app experience.
- A single physical form can support many personalities and collectible identities.
- Ride telemetry can be made emotionally legible rather than looking like a fitness tracker.
- Core Resonance gives nearby ownership a social payoff.
- Guardian Mode can exist without dominating the child experience.
- The interface can be tested with children before the firmware is complete.

## Phase 0 - Put the prototype on a phone

**Goal:** validate the story, interface, and delight loop immediately.

1. Follow `GET_APP_ON_IPHONE.md`.
2. Run onboarding with a child without explaining it first.
3. Observe whether they understand:
   - the shard chose a rider;
   - motion activates it;
   - riding charges it;
   - another Core can be found nearby;
   - new Cores can be collected.
4. Record confusion points before adding more features.

**Success signal:** the child asks to start a ride or find another Core without being prompted.

## Phase 1 - Fix the nRF52840 Sense motion foundation

The uploaded `nrf52840-motion` project currently reads a generic LIS3DH-style device at I2C address `0x19`. The XIAO nRF52840 Sense onboard IMU is not represented by that register map. Do not tune thresholds until the correct onboard sensor driver and device-tree binding are working.

Recommended sequence:

1. Confirm the exact XIAO nRF52840 Sense revision and onboard IMU model.
2. Use the Zephyr sensor driver and device-tree node for that IMU rather than manual register reads.
3. Print acceleration and gyroscope values over serial.
4. Establish three motion states:
   - dormant;
   - moving;
   - high-energy motion.
5. Add impact-candidate detection as an event log only, not a safety alert.
6. Drive the integrated-amplifier speaker board with simple wake, charge, and impact-candidate sounds.
7. Verify battery behavior and sleep current.

**Exit criteria:** the toy reliably wakes when mounted to a bike or scooter, remains quiet at rest, and does not false-trigger continuously from normal handling.

## Phase 2 - Implement the Power Core BLE service

Use `FirmwareContract/POWERCORE_BLE_PROTOCOL.md` as the contract between firmware and iOS.

Minimum firmware service:

- Advertise the Power Core primary service UUID.
- Return a stable factory serial through Device Info.
- Notify Live Status at 2-5 Hz while riding and at a slower interval while idle.
- Expose active sound-slot selection.
- Do not implement audio transfer until status and reconnect are solid.

The iOS app already contains:

- scanning;
- pairing confirmation;
- serial-based known-device persistence;
- auto-reconnect;
- device information display;
- live status decoding;
- encounter event decoding;
- sound-slot selection;
- chunked PCM transfer scaffolding.

**Exit criteria:** battery, motion state, speed proxy, resonance strength, and active sound update on the phone from the physical toy.

## Phase 3 - Make ride telemetry real

### Speed

An IMU alone cannot provide reliable long-duration bicycle speed because integration drift accumulates quickly. Choose one of these approaches:

1. **Phone GPS speed** - fastest prototype, but requires the phone to be present and location permission.
2. **Wheel magnet/Hall sensor** - highly reliable, low-power, and works without a phone, but adds installation complexity.
3. **IMU-derived intensity rather than true speed** - easiest toy behavior; call it Energy or Boost rather than claiming accurate speed.
4. **Optional GPS in the toy** - higher cost, power, antenna, startup, privacy, and certification burden.

For the first toy, use motion intensity for sounds and energy. Use phone GPS only for app distance when a parent enables it. Avoid displaying precise speed from IMU estimates unless validated.

### Ride state machine

```text
Dormant -> Wake Candidate -> Active Ride -> Coasting -> Dormant
```

Use hysteresis and dwell times so sound does not chatter between states.

**Exit criteria:** the app's displayed state matches what a rider feels at least 95% of the time in ordinary riding tests.

## Phase 4 - Core Resonance between toys

### Recommended architecture

The toys should recognize one another directly through BLE advertising and scanning. The phone should receive a completed encounter event rather than needing to discover every child's phone.

### Privacy design

Never broadcast:

- a child's name;
- account ID;
- GPS location;
- permanent hardware serial.

Broadcast a rotating ephemeral Core ID, Core type, protocol version, and encounter nonce. Rotate identifiers periodically and after power cycles.

### False-positive protection

Require:

- RSSI above a calibrated threshold;
- continuous proximity for roughly 3-5 seconds;
- a cooldown before the same pair can earn another reward;
- a nonce or replay check.

### Experience

When resonance completes:

1. Both toys play a synchronized signature.
2. Both light rings animate.
3. Each app receives an Encounter Event.
4. The app awards energy and records a lore-style encounter.
5. A shared mission may unlock.

**Exit criteria:** two toys consistently resonate at child-to-child riding distance without triggering across a house or from a passing car.

## Phase 5 - Sound system

Start with a constrained sound engine:

- wake sound;
- idle personality chirp;
- movement loop with intensity tiers;
- resonance sound;
- low-battery cue;
- shutdown cue.

Do not stream audio over BLE during riding. Transfer assets ahead of time and play locally.

For the integrated-amplifier speaker board:

1. Identify whether its input is analog, PWM, or digital audio.
2. Measure supply voltage and peak current.
3. Add local decoupling near the amplifier.
4. Prevent startup pops.
5. Limit maximum sound pressure for a child-worn/child-adjacent product.

## Phase 6 - Account and backend

Do not build a full social network first. A minimal backend should provide:

- parent account;
- child profile alias without public discoverability;
- owned Core serials;
- mission definitions;
- collectible unlock state;
- sound-pack entitlements;
- firmware release metadata;
- push-notification tokens for validated alerts.

Use a privacy-by-default model. Nearby resonance should work locally even if the backend is offline.

## Phase 7 - Guardian Mode and safety

Treat safety as a separate engineering program.

Before presenting crash detection as functional:

- define impact and non-impact datasets;
- collect controlled ride and drop data;
- characterize false positives and false negatives;
- implement a cancellation window;
- determine whether the phone, toy, or cloud sends the alert;
- test loss of Bluetooth, loss of phone power, and loss of network;
- review applicable toy, radio, battery, privacy, and product-liability requirements.

Until then, use the exact prototype disclaimer already displayed in the app.

## Phase 8 - TestFlight and field testing

1. Enroll in the Apple Developer Program.
2. Create App Store Connect records and signing identifiers.
3. Add privacy manifests and final usage descriptions.
4. Add analytics limited to product behavior, with parental consent as required.
5. Add crash reporting.
6. Upload through Xcode Organizer.
7. Begin with internal testers.
8. Add Ben and Dylan as external testers after the hardware protocol stabilizes.

## Suggested two-week execution sprint

### Days 1-2

- Put the app on your iPhone.
- Validate onboarding and navigation.
- Confirm app icon and launch experience.

### Days 3-5

- Correct the XIAO Sense IMU integration.
- Produce serial motion telemetry.
- Trigger wake sound and LED behavior.

### Days 6-8

- Add the Power Core BLE service and Device Info.
- Pair and reconnect from the app.
- Send Live Status packets.

### Days 9-10

- Map real motion to energy tiers.
- Tune Ride Mode visual response.
- Test mounting positions.

### Days 11-12

- Prototype rotating BLE encounter advertisements.
- Test two physical boards in the same room and outdoors.

### Days 13-14

- Conduct child usability testing.
- Record battery runtime, false wakes, disconnects, and delight moments.
- Decide whether the next investment is enclosure, audio, resonance, or parent features.

## Go/no-go questions

Proceed aggressively if children independently understand the fantasy, want to ride again, and care which Core they own.

Pause and simplify if the app requires adult explanation, the sound becomes annoying quickly, mounting is difficult, or the collectibility does not matter to children.
