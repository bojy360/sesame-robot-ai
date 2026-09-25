#pragma once

#include "motion_controller.hpp"

extern "C" {
#include "esp_err.h"
#include "esp_http_server.h"
}

namespace sesame {

class WebController {
public:
    explicit WebController(MotionController& motion) : motion_(motion) {}
    esp_err_t Start();

    static constexpr const char* kApSsid = "Sesame-Controller";
    static constexpr const char* kApPassword = "12345678";

private:
    static WebController* Self(httpd_req_t* request);
    static esp_err_t RootHandler(httpd_req_t* request);
    static esp_err_t CommandHandler(httpd_req_t* request);
    static esp_err_t GetSettingsHandler(httpd_req_t* request);
    static esp_err_t SetSettingsHandler(httpd_req_t* request);
    static esp_err_t StatusHandler(httpd_req_t* request);
    static esp_err_t ApiCommandHandler(httpd_req_t* request);
    static esp_err_t WifiStatusHandler(httpd_req_t* request);
    static esp_err_t WifiUnsupportedHandler(httpd_req_t* request);
    static esp_err_t CaptiveFallbackHandler(httpd_req_t* request);

    esp_err_t StartAccessPoint();
    esp_err_t StartHttpServer();
    esp_err_t SubmitNamed(const char* name);

    MotionController& motion_;
    httpd_handle_t server_ = nullptr;
};

}  // namespace sesame
