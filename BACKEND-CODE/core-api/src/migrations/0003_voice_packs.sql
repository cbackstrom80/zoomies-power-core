-- Core Voices (PLANNING plan doc "Core Voices — Unlockable Synthesized
-- Sounds"). Unlike sample-based sound packs, a voice is a small set of
-- real-time synthesis parameters baked into every device's firmware
-- (VOICE_TABLE in DEVICE-FIRMWARE/src/main.cpp) -- there's no audio asset
-- to download, so master_asset_key/preview_asset_key stay NULL for these
-- rows (the new description column carries the character blurb instead).
-- The catalog's only job for a voice pack is tracking price/ownership;
-- voice_index is what the app writes to the toy's active_voice
-- characteristic once purchased.
--
-- Voice index 0 (the free click-tier engine, PCM-based, unchanged from
-- earlier firmware work) intentionally has no catalog row here, same as
-- how SoundPack.swift's existing builtIns (bump/speedLoop) are hardcoded
-- client-side rather than fetched -- it's not purchasable, so there's
-- nothing for a catalog/entitlement row to track.

ALTER TABLE catalog_sound_packs
    ADD COLUMN pack_type   TEXT NOT NULL DEFAULT 'sample' CHECK (pack_type IN ('sample', 'voice')),
    ADD COLUMN voice_index INTEGER,
    -- Plain display text (the character blurb, e.g. "Bright, fast, high
    -- whine..."). Deliberately separate from preview_asset_key, which
    -- catalog.ts passes straight into presignDownloadUrl() as a real S3
    -- object key -- putting description text there would produce a
    -- presigned URL for a file that doesn't exist.
    ADD COLUMN description TEXT,
    ADD CONSTRAINT voice_index_matches_pack_type
        CHECK ((pack_type = 'voice') = (voice_index IS NOT NULL));

-- One catalog row per firmware voice index -- never two packs pointing at
-- the same on-device voice.
CREATE UNIQUE INDEX catalog_sound_packs_voice_index_uq
    ON catalog_sound_packs (voice_index) WHERE voice_index IS NOT NULL;

-- 5 free voices (rocket_core, dragon_core, ion_engine, heartbeat_core,
-- plus voice 0 which has no row here) ship is_built_in=true with no
-- Apple product ID, matching the existing bump/speedLoop convention.
-- $0.99 flat pricing here is a placeholder -- real pricing/bundle SKUs
-- are a business decision, not an architecture one (see plan doc).
INSERT INTO catalog_sound_packs
    (id, name, apple_product_id, pack_type, voice_index, is_built_in, price_display, description)
VALUES
    ('voice.rocket_core', 'Rocket Core', NULL, 'voice', 1, true, NULL, 'Bright, fast, high whine -- built for impossible speed'),
    ('voice.dragon_core', 'Dragon Core', NULL, 'voice', 2, true, NULL, 'Deep, powerful growl with sub-bass weight'),
    ('voice.ghost_core', 'Ghost Core', 'com.powercore.toys.voice.ghost_core', 'voice', 3, false, '$0.99', 'Airy, breathy, ethereal -- soft noise texture'),
    ('voice.storm_core', 'Storm Core', 'com.powercore.toys.voice.storm_core', 'voice', 4, false, '$0.99', 'Turbulent, chaotic detuned beating'),
    ('voice.phoenix_core', 'Phoenix Core', 'com.powercore.toys.voice.phoenix_core', 'voice', 5, false, '$0.99', 'Warm, rising, glowing shimmer buildup'),
    ('voice.titan_core', 'Titan Core', 'com.powercore.toys.voice.titan_core', 'voice', 6, false, '$0.99', 'Massive, huge sub-bass, slow and powerful'),
    ('voice.prism_core', 'Prism Core', 'com.powercore.toys.voice.prism_core', 'voice', 7, false, '$0.99', 'Crystalline, glassy, bright clean overtones'),
    ('voice.void_core', 'Void Core', 'com.powercore.toys.voice.void_core', 'voice', 8, false, '$0.99', 'Dark, minimal, sparse, near-silent at idle'),
    ('voice.ion_engine', 'Ion Engine', NULL, 'voice', 9, true, NULL, 'Clean, precise, tight efficient hum'),
    ('voice.plasma_drift', 'Plasma Drift', 'com.powercore.toys.voice.plasma_drift', 'voice', 10, false, '$0.99', 'Smooth detuned pad, slow evolving warmth'),
    ('voice.quantum_pulse', 'Quantum Pulse', 'com.powercore.toys.voice.quantum_pulse', 'voice', 11, false, '$0.99', 'Rhythmic amplitude throb layered on the hum'),
    ('voice.nebula_wash', 'Nebula Wash', 'com.powercore.toys.voice.nebula_wash', 'voice', 12, false, '$0.99', 'Wide, airy, ambient -- heavy soft noise wash'),
    ('voice.warp_core', 'Warp Core', 'com.powercore.toys.voice.warp_core', 'voice', 13, false, '$0.99', 'Dramatic wide range, powerful shimmer buildup'),
    ('voice.cyber_hive', 'Cyber Hive', 'com.powercore.toys.voice.cyber_hive', 'voice', 14, false, '$0.99', 'Buzzy, digital, slightly detuned swarm texture'),
    ('voice.solar_flare', 'Solar Flare', 'com.powercore.toys.voice.solar_flare', 'voice', 15, false, '$0.99', 'Bright, hot, energetic fast shimmer'),
    ('voice.deep_orbit', 'Deep Orbit', 'com.powercore.toys.voice.deep_orbit', 'voice', 16, false, '$0.99', 'Low, slow, spacious, contemplative'),
    ('voice.static_field', 'Static Field', 'com.powercore.toys.voice.static_field', 'voice', 17, false, '$0.99', 'Electric, noisy, buzzy harmonic edge'),
    ('voice.crystal_resonance', 'Crystal Resonance', 'com.powercore.toys.voice.crystal_resonance', 'voice', 18, false, '$0.99', 'Bell-like, very clean, sparse and bright'),
    ('voice.magma_core', 'Magma Core', 'com.powercore.toys.voice.magma_core', 'voice', 19, false, '$0.99', 'Deep growl, slow menace, warm saturation'),
    ('voice.aurora_wave', 'Aurora Wave', 'com.powercore.toys.voice.aurora_wave', 'voice', 20, false, '$0.99', 'Smooth dreamy beating, gentle building shimmer'),
    ('voice.thruster_ignition', 'Thruster Ignition', 'com.powercore.toys.voice.thruster_ignition', 'voice', 21, false, '$0.99', 'Rocket blast -- heavy noise, aggressive rising roar'),
    ('voice.combustion_engine', 'Combustion Engine', 'com.powercore.toys.voice.combustion_engine', 'voice', 22, false, '$0.99', 'Chugging piston-engine gate, rate rises with speed'),
    ('voice.turbine_spool', 'Turbine Spool', 'com.powercore.toys.voice.turbine_spool', 'voice', 23, false, '$0.99', 'Jet turbine spool-up whine, filtered noise roar'),
    ('voice.afterburner', 'Afterburner', 'com.powercore.toys.voice.afterburner', 'voice', 24, false, '$0.99', 'Big distorted blast, heavy clipping, dramatic rise'),
    ('voice.reactor_pulse', 'Reactor Pulse', 'com.powercore.toys.voice.reactor_pulse', 'voice', 25, false, '$0.99', 'Rhythmic reactor throb, punchy gated envelope'),
    ('voice.heartbeat_core', 'Heartbeat Core', NULL, 'voice', 26, true, NULL, 'Slow-to-fast heartbeat pulse -- built for the ''connected'' feel'),
    ('voice.grav_drive', 'Grav Drive', 'com.powercore.toys.voice.grav_drive', 'voice', 27, false, '$0.99', 'Deep rumble with granular chop -- sci-fi propulsion'),
    ('voice.booster_rocket', 'Booster Rocket', 'com.powercore.toys.voice.booster_rocket', 'voice', 28, false, '$0.99', 'Aggressive rising blast, ignition burst then roar'),
    ('voice.turbo_charge', 'Turbo Charge', 'com.powercore.toys.voice.turbo_charge', 'voice', 29, false, '$0.99', 'Whining turbo spool-up, bright with grain'),
    ('voice.pulse_cannon', 'Pulse Cannon', 'com.powercore.toys.voice.pulse_cannon', 'voice', 30, false, '$0.99', 'Sharp rhythmic energy pulses, electric attack'),
    ('voice.static_thrust', 'Static Thrust', 'com.powercore.toys.voice.static_thrust', 'voice', 31, false, '$0.99', 'Raw, lo-fi, choppy downsampled engine texture'),
    ('voice.overdrive_core', 'Overdrive Core', 'com.powercore.toys.voice.overdrive_core', 'voice', 32, false, '$0.99', 'Distorted, aggressive, gritty clipped tone'),
    ('voice.ion_thruster', 'Ion Thruster', 'com.powercore.toys.voice.ion_thruster', 'voice', 33, false, '$0.99', 'Cleaner propulsion whine with subtle grain'),
    ('voice.shockwave_burst', 'Shockwave Burst', 'com.powercore.toys.voice.shockwave_burst', 'voice', 34, false, '$0.99', 'Big transient kick at acceleration, decays into grain'),
    ('voice.resonance_chug', 'Resonance Chug', 'com.powercore.toys.voice.resonance_chug', 'voice', 35, false, '$0.99', 'Rhythmic mechanical chug blended with tonal resonance');
