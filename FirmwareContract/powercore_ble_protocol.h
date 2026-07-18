#ifndef POWERCORE_BLE_PROTOCOL_H
#define POWERCORE_BLE_PROTOCOL_H

#include <stdint.h>

#define POWERCORE_PROTOCOL_VERSION 1u
#define POWERCORE_SERVICE_UUID "7A0A0001-8B3D-4F6E-9C2A-1E5B6D7F0001"
#define POWERCORE_AUDIO_CHUNK_UUID "7A0A0002-8B3D-4F6E-9C2A-1E5B6D7F0001"
#define POWERCORE_TRANSFER_CONTROL_UUID "7A0A0003-8B3D-4F6E-9C2A-1E5B6D7F0001"
#define POWERCORE_ACTIVE_SOUND_UUID "7A0A0004-8B3D-4F6E-9C2A-1E5B6D7F0001"
#define POWERCORE_DEVICE_INFO_UUID "7A0A0005-8B3D-4F6E-9C2A-1E5B6D7F0001"
#define POWERCORE_LIVE_STATUS_UUID "7A0A0006-8B3D-4F6E-9C2A-1E5B6D7F0001"
#define POWERCORE_ENCOUNTER_EVENT_UUID "7A0A0007-8B3D-4F6E-9C2A-1E5B6D7F0001"
// Core Voices (synthesized, not sample-based -- see PLANNING plan doc
// "Core Voices — Unlockable Synthesized Sounds"): read/write, selects
// which VOICE_TABLE index plays. Firmware rejects a write for an index
// not present in the unlocked-voices bitmap (see below) and leaves the
// active voice unchanged.
#define POWERCORE_ACTIVE_VOICE_UUID "7A0A0008-8B3D-4F6E-9C2A-1E5B6D7F0001"
// Write-only 8-byte bitmap (bit N = voice index N unlocked), sent by the
// phone after syncing purchases and on every reconnect. No cryptographic
// proof of entitlement -- same trust model as the rest of this contract,
// appropriate for a kids' toy rather than a DRM system.
#define POWERCORE_VOICE_ENTITLEMENTS_UUID "7A0A0009-8B3D-4F6E-9C2A-1E5B6D7F0001"

enum powercore_status_flags {
    POWERCORE_FLAG_IN_MOTION = 1u << 0,
    POWERCORE_FLAG_IMPACT_CANDIDATE = 1u << 1,
    POWERCORE_FLAG_NIGHT_LIGHTING = 1u << 2,
    POWERCORE_FLAG_NEARBY_CORE = 1u << 3,
};

enum powercore_core_kind {
    POWERCORE_ROCKET = 1,
    POWERCORE_DRAGON = 2,
    POWERCORE_GHOST = 3,
    POWERCORE_STORM = 4,
    POWERCORE_PHOENIX = 5,
    POWERCORE_TITAN = 6,
    POWERCORE_PRISM = 7,
    POWERCORE_VOID = 8,
};

#pragma pack(push, 1)
typedef struct {
    uint64_t serial_id_le;
    uint8_t model_type;
    uint8_t firmware_major;
    uint8_t firmware_minor;
    uint32_t flash_used_bytes_le;
    uint32_t flash_total_bytes_le;
    uint8_t reserved;
} powercore_device_info_v1_t;

typedef struct {
    uint8_t protocol_version;
    uint8_t battery_percent;
    uint8_t flags;
    uint8_t reserved;
    uint16_t speed_deci_kph_le;
    uint16_t motion_magnitude_mg_le;
    uint8_t resonance_strength;
    uint8_t active_sound_slot;
    uint16_t sequence_le;
} powercore_live_status_v1_t;

typedef struct {
    uint8_t protocol_version;
    uint8_t remote_core_kind;
    uint8_t signal_strength;
    uint8_t flags;
    uint64_t ephemeral_id_le;
    uint32_t encounter_nonce_le;
} powercore_encounter_event_v1_t;
#pragma pack(pop)

_Static_assert(sizeof(powercore_device_info_v1_t) == 20, "device info must be 20 bytes");
_Static_assert(sizeof(powercore_live_status_v1_t) == 12, "live status must be 12 bytes");
_Static_assert(sizeof(powercore_encounter_event_v1_t) == 16, "encounter event must be 16 bytes");

#endif
