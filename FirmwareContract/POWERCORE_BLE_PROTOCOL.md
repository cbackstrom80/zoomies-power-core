# Power Core BLE Protocol v1

## Primary service

```text
7A0A0001-8B3D-4F6E-9C2A-1E5B6D7F0001
```

## Characteristics

| Suffix | Purpose | Direction |
|---|---|---|
| `0002` | Audio chunk | App writes PCM chunks |
| `0003` | Transfer control | App writes; toy notifies progress/completion |
| `0004` | Active sound slot | Read/write |
| `0005` | Device information | Read |
| `0006` | Live status | Notify |
| `0007` | Encounter event | Notify |

All UUIDs use the same base shown in the Swift source.

## Device Info payload - 20 bytes

```text
0..7    serialID UInt64 LE
8       modelType UInt8
9       firmware major UInt8
10      firmware minor UInt8
11..14  flash used bytes UInt32 LE
15..18  flash total bytes UInt32 LE
19      reserved
```

## Live Status payload - 12 bytes

```text
0       protocol version = 1
1       battery percent 0..100
2       flags:
          bit 0 in motion
          bit 1 impact candidate detected
          bit 2 night lighting enabled
          bit 3 nearby Core detected
3       reserved
4..5    speed or motion-intensity proxy in 0.1 kph units, UInt16 LE
6..7    motion magnitude in milli-g, UInt16 LE
8       resonance strength 0..100
9       active sound slot
10..11  sequence UInt16 LE
```

If the value is not validated as true speed, firmware should send a motion-intensity proxy and the app label should be adjusted before production.

## Encounter Event payload - 16 bytes

```text
0       protocol version = 1
1       remote Core kind: 1 rocket, 2 dragon, 3 ghost, 4 storm,
                          5 phoenix, 6 titan, 7 prism, 8 void
2       signal strength 0..100
3       flags/reserved
4..11   rotating ephemeral Core ID UInt64 LE
12..15  encounter nonce UInt32 LE
```

The encounter payload must not include a child's name, account ID, location, or permanent serial.

## Notification cadence

- Active ride: Live Status at 2-5 Hz
- Idle but connected: 0.2-1 Hz
- Encounter Event: once after dwell and cooldown requirements are met

## Audio format

- Mono
- Signed 16-bit little-endian PCM
- 16 kHz
- Transfer in conservative 180-byte chunks until negotiated MTU behavior is confirmed
