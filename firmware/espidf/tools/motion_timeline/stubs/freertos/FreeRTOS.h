#pragma once
#include <stdint.h>
// Host stub: 1 tick = 1 ms, matching CONFIG_FREERTOS_HZ=1000.
typedef uint32_t TickType_t;
typedef int BaseType_t;
typedef unsigned int UBaseType_t;
typedef void* QueueHandle_t;
typedef void* TaskHandle_t;
typedef void* SemaphoreHandle_t;
#define pdMS_TO_TICKS(ms) ((TickType_t)(ms))
#define pdTRUE 1
#define pdPASS 1
#define portMAX_DELAY 0xffffffffu
