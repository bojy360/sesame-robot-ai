#pragma once
#include "FreeRTOS.h"
typedef void (*TaskFunction_t)(void*);
BaseType_t xTaskCreate(TaskFunction_t entry, const char* name, uint32_t stack, void* arg,
                       UBaseType_t priority, TaskHandle_t* task);
void vTaskDelay(TickType_t ticks);
TickType_t xTaskGetTickCount(void);
