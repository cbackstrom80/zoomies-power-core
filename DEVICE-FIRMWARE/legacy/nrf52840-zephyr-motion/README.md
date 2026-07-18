# nRF52840 Motion Blink

A Zephyr / nRF Connect SDK sample for reading an IMU and blinking an LED on motion.

## Build

1. Install nRF Connect SDK and Zephyr toolchain.
2. Source the Zephyr environment:

```bash
source ~/nrfconnect/sdk-nrf/zephyr/zephyr-env.sh
```

3. Build for a Nordic nRF52840 board:

```bash
cd /Users/cbackstrom/esp32-bike-sound/nrf52840-motion
west build -b nrf52840dk_nrf52840
```

4. Flash:

```bash
west flash
```

## Notes

- This example uses `I2C_0` and a generic LIS3DH-style IMU at address `0x19`.
- If your board is the XIAO nRF52840, you may need to change the board target or an external LED pin.
- Update `src/main.c` for your actual IMU address and register setup.
