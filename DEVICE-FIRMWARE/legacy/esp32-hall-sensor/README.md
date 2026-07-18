# ESP32 Bike Speed Sound Toy

This is a simple ESP-IDF project for an ESP32 that detects bike wheel rotation and plays a faster tone as the bike moves faster.

## Hardware

- ESP32 board
- Hall effect sensor or reed switch on the bike fork
- Small active/passive speaker or piezo buzzer
- Magnet attached to the wheel rim

## Wiring

- `HALL_GPIO` -> `GPIO34` (wheel sensor input)
- `BUZZER_GPIO` -> `GPIO25` (speaker/buzzer output)
- Sensor ground -> GND
- Sensor Vcc -> 3.3V
- Speaker negative -> GND
- Speaker positive -> GPIO25

If using a passive buzzer, connect it through a small resistor.

## Build and flash

1. Install ESP-IDF and set up the environment.
2. In the project folder:

```bash
cd /Users/cbackstrom/esp32-bike-sound
idf.py set-target esp32
idf.py build
idf.py flash
```

3. Open the serial monitor:

```bash
idf.py monitor
```

## How it works

- The hall sensor detects wheel pulses.
- The code measures time between pulses to estimate speed.
- The buzzer frequency increases as wheel speed increases.

## Notes

- If you want multiple pulses per revolution, adjust the frequency scaling.
- You can change `HALL_GPIO` and `BUZZER_GPIO` in `main/main.c`.
