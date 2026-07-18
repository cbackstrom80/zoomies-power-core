#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/gpio.h"
#include "driver/ledc.h"
#include "esp_timer.h"
#include "esp_log.h"

#define HALL_GPIO     GPIO_NUM_34
#define BUZZER_GPIO   GPIO_NUM_25

static const char *TAG = "bike-sound";
static volatile int64_t s_last_pulse_us = 0;
static volatile int64_t s_pulse_interval_us = 0;
static portMUX_TYPE s_pulse_mux = portMUX_INITIALIZER_UNLOCKED;

static void IRAM_ATTR hall_isr_handler(void *arg)
{
    int64_t now = esp_timer_get_time();
    portENTER_CRITICAL_ISR(&s_pulse_mux);
    if (s_last_pulse_us > 0) {
        s_pulse_interval_us = now - s_last_pulse_us;
    }
    s_last_pulse_us = now;
    portEXIT_CRITICAL_ISR(&s_pulse_mux);
}

static void pwm_init(void)
{
    ledc_timer_config_t ledc_timer = {
        .speed_mode       = LEDC_HIGH_SPEED_MODE,
        .duty_resolution  = LEDC_TIMER_10_BIT,
        .timer_num        = LEDC_TIMER_0,
        .freq_hz          = 1000,
        .clk_cfg          = LEDC_AUTO_CLK,
    };
    ledc_timer_config(&ledc_timer);

    ledc_channel_config_t ledc_channel = {
        .speed_mode     = LEDC_HIGH_SPEED_MODE,
        .channel        = LEDC_CHANNEL_0,
        .timer_sel      = LEDC_TIMER_0,
        .intr_type      = LEDC_INTR_DISABLE,
        .gpio_num       = BUZZER_GPIO,
        .duty           = 512,
        .hpoint         = 0,
    };
    ledc_channel_config(&ledc_channel);
}

static void hall_sensor_init(void)
{
    gpio_config_t io_conf = {
        .pin_bit_mask = 1ULL << HALL_GPIO,
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_POSEDGE,
    };
    gpio_config(&io_conf);

    gpio_install_isr_service(0);
    gpio_isr_handler_add(HALL_GPIO, hall_isr_handler, NULL);
}

void app_main(void)
{
    ESP_LOGI(TAG, "Starting ESP32 bike speed sound toy");
    pwm_init();
    hall_sensor_init();

    float smoothed_freq = 0.0f;
    int64_t last_pulse_read_us = 0;

    while (true) {
        int64_t interval_us;
        portENTER_CRITICAL(&s_pulse_mux);
        interval_us = s_pulse_interval_us;
        s_pulse_interval_us = 0;
        last_pulse_read_us = s_last_pulse_us;
        portEXIT_CRITICAL(&s_pulse_mux);

        int64_t now = esp_timer_get_time();
        float target_freq = 0.0f;

        if (interval_us > 0 && (now - last_pulse_read_us) < 500000) {
            float rpm = 60e6f / interval_us;
            target_freq = 300.0f + 25.0f * rpm;
            if (target_freq > 2200.0f) {
                target_freq = 2200.0f;
            }
        }

        smoothed_freq += (target_freq - smoothed_freq) * 0.08f;

        if (smoothed_freq < 1.0f) {
            ledc_set_duty(LEDC_HIGH_SPEED_MODE, LEDC_CHANNEL_0, 0);
            ledc_update_duty(LEDC_HIGH_SPEED_MODE, LEDC_CHANNEL_0);
        } else {
            ledc_set_freq(LEDC_HIGH_SPEED_MODE, LEDC_TIMER_0, (int)smoothed_freq);
            ledc_set_duty(LEDC_HIGH_SPEED_MODE, LEDC_CHANNEL_0, 512);
            ledc_update_duty(LEDC_HIGH_SPEED_MODE, LEDC_CHANNEL_0);
        }

        ESP_LOGI(TAG, "pulse interval=%lld us, freq=%.1f Hz", interval_us, smoothed_freq);
        vTaskDelay(pdMS_TO_TICKS(50));
    }
}
