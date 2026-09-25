# Sesame 控制器 App

Flutter 移动端控制器，适配当前 ESP-IDF 与 Arduino 固件的 HTTP API。

## 使用

1. 烧录 `firmware/espidf` 并开机。
2. 手机连接 `Sesame-Controller` Wi-Fi，密码 `12345678`。
3. 打开 App，保留默认地址 `http://192.168.4.1`，点击检测连接。
4. 使用方向、动作、表情和紧急停止控制机器人。

方向、动作、站立和停止沿用 H5 控制器的 `GET /cmd` 协议，因此可兼容两套现有固件。表情使用固件提供的 `POST /api/command` 接口。固件以后接入局域网时，直接把地址改成机器人的 IP 或域名。Android 已允许访问机器人本地 HTTP 服务。

## 开发

```sh
cd app/flutter_sesame
flutter pub get
flutter test
flutter run
```

> 安全提示：App 的“紧急停止”是软件停止。控制器、I2C 总线、舵机或供电异常时，断开伺服电源才是可靠的机械急停方式。
