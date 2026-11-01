#include "crash_report.hpp"

#include <cstdio>

extern "C" {
#include "esp_core_dump.h"
#include "esp_log.h"
}

namespace sesame {
namespace {

constexpr char kLogTag[] = "sesame_cam_crash";
char g_report[320] = "null";

}  // namespace

void LoadCrashReport() {
    if (esp_core_dump_image_check() != ESP_OK) return;  // no (valid) dump
    esp_core_dump_summary_t summary = {};
    if (esp_core_dump_get_summary(&summary) == ESP_OK) {
        int length = snprintf(g_report, sizeof(g_report),
                              "{\"task\":\"%.15s\",\"pc\":\"0x%08lx\",\"cause\":%lu,"
                              "\"vaddr\":\"0x%08lx\",\"bt\":[",
                              summary.exc_task, static_cast<unsigned long>(summary.exc_pc),
                              static_cast<unsigned long>(summary.ex_info.exc_cause),
                              static_cast<unsigned long>(summary.ex_info.exc_vaddr));
        const esp_core_dump_bt_info_t& bt = summary.exc_bt_info;
        for (uint32_t i = 0; i < bt.depth && i < 16 && length < 280; ++i) {
            length += snprintf(g_report + length, sizeof(g_report) - length, "%s\"0x%08lx\"",
                               i == 0 ? "" : ",", static_cast<unsigned long>(bt.bt[i]));
        }
        snprintf(g_report + length, sizeof(g_report) - length, "],\"corrupted\":%s}",
                 bt.corrupted ? "true" : "false");
        ESP_LOGW(kLogTag, "previous run crashed: %s", g_report);
    }
    esp_core_dump_image_erase();
}

const char* CrashReportJson() { return g_report; }

}  // namespace sesame
