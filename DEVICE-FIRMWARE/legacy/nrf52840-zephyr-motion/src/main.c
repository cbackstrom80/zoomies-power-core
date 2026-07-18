#include <zephyr/kernel.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/drivers/i2c.h>
#include <zephyr/sys/printk.h>

#define IMU_ADDR 0x19
#define IMU_REG_CTRL1 0x20
#define IMU_REG_CTRL4 0x23
#define IMU_REG_OUT_X_L 0x28

#define MOTION_THRESHOLD 2000

static const struct device *i2c_dev;
static const struct device *led_dev;
static const struct gpio_dt_spec led = GPIO_DT_SPEC_GET_OR(DT_ALIAS(led0), gpios, {0});

static int imu_write_reg(uint8_t reg, uint8_t value)
{
    return i2c_reg_write_byte(i2c_dev, IMU_ADDR, reg, value);
}

static int imu_read_axes(int16_t axes[3])
{
    uint8_t buf[6];
    int ret = i2c_burst_read(i2c_dev, IMU_ADDR, IMU_REG_OUT_X_L | 0x80, buf, 6);
    if (ret < 0) {
        return ret;
    }

    axes[0] = (int16_t)(buf[1] << 8 | buf[0]);
    axes[1] = (int16_t)(buf[3] << 8 | buf[2]);
    axes[2] = (int16_t)(buf[5] << 8 | buf[4]);
    return 0;
}

void main(void)
{
    int16_t prev[3] = {0};
    int16_t current[3] = {0};

    printk("Starting nRF52840 motion blink sample\n");

    i2c_dev = device_get_binding("I2C_0");
    if (!i2c_dev) {
        printk("I2C device not found\n");
        return;
    }

    if (!device_is_ready(led.dev)) {
        printk("LED device not ready\n");
        return;
    }

    if (gpio_pin_configure_dt(&led, GPIO_OUTPUT_INACTIVE) < 0) {
        printk("Failed to configure LED pin\n");
        return;
    }

    /* Configure a generic LIS3DH-style IMU */
    imu_write_reg(IMU_REG_CTRL1, 0x57); /* 100 Hz, all axes enabled */
    imu_write_reg(IMU_REG_CTRL4, 0x88); /* high resolution, +/- 4g */

    while (1) {
        if (imu_read_axes(current) == 0) {
            int dx = abs(current[0] - prev[0]);
            int dy = abs(current[1] - prev[1]);
            int dz = abs(current[2] - prev[2]);

            if (dx > MOTION_THRESHOLD || dy > MOTION_THRESHOLD || dz > MOTION_THRESHOLD) {
                gpio_pin_set(led.dev, led.pin, 1);
                k_msleep(100);
                gpio_pin_set(led.dev, led.pin, 0);
                k_msleep(100);
            }

            prev[0] = current[0];
            prev[1] = current[1];
            prev[2] = current[2];
        }

        k_msleep(200);
    }
}
