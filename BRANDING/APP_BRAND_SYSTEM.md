# Power Core App Brand System

## Brand premise

The interface is not a settings utility with science-fiction decoration. It is the screen through which a child sees that the physical shard is alive.

## Visual hierarchy

1. The active Core is the hero.
2. Motion and energy are the primary feedback systems.
3. Missions and encounters explain why the child should ride again.
4. Device management stays one layer below the fantasy.
5. Guardian Mode uses the same universe but is calmer, clearer, and more literal.

## Palette

- Core Orange `#FF6A00`: brand, calls to action, legendary rarity
- Energy Blue `#00B8FF`: telemetry, speed, Bluetooth, rare rarity
- Cosmic Violet `#B15CFF`: resonance, XP, epic rarity
- Magenta `#FF3CF0`: high-energy secondary effects
- Toxic Green `#32FF84`: connected, healthy, charged, successful
- Space `#080F17`: primary background
- Deep Slate `#141B24`: card surfaces
- Alert Red `#FF453A`: actual warnings only

## Typography

No font files are bundled. The app uses Apple's system typefaces with rounded and monospaced designs, heavy weight, tracking, and uppercase display labels to evoke the angular concept typography while remaining accessible and legally simple.

## Components

- `PowerCoreBackground`: cinematic space art with dark readability overlay
- `NeonCard`: dark slate surface with a restrained colored edge
- `StatusPill`: short connected, active, legendary, or warning status
- `EnergyBar`: progress, charge, mission, and collection completion
- `CoreArtView`: animated active-Core artwork
- `MetricTile`: battery, resonance, ride time, speed, distance
- `PrimaryGlowButtonStyle`: one dominant action per screen

## Motion rules

- Slow pulsing communicates that a Core is alive.
- Telemetry transitions should be smooth, not noisy.
- Resonance can be dramatic because it is infrequent.
- Safety alerts should not use playful animation.
- Respect Reduce Motion in a production accessibility pass.

## Kid and parent separation

Kid-facing screens speak in story language: Core, energy, resonance, transmission, archive.

Guardian Mode speaks literally: battery, crash event, location, safe zone, ride history. It also clearly labels prototype functionality so parents are not misled.
