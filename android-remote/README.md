# DIT 导播台（Android 无线遥控器）

配合 DITAutoImport v3.6.1+ 的「局域网遥控」功能使用。纯 Java 8 + 原生 Android View 编写，零第三方依赖、无需 Gradle。

## 安装与连接

1. 在 Release 页面下载已签名的 `DIT-Remote.apk`（Android 8.0 / API 26 及以上），传到手机直接安装。
2. Mac 上打开 DITAutoImport，点菜单栏图标勾选 **「开启局域网遥控（仅限同一 Wi-Fi）」**，记下菜单里显示的 6 位 PIN。
3. 手机连与 Mac **同一个局域网 Wi-Fi**，打开 App 输入 PIN 后点 **「自动查找 Mac」**（或手动填 Mac 局域网 IP）。

## 功能

- 音画切机 `1/2/3`、只切画面 `4/5/6`、六组画中画 `Z–M`、AFV 跟随开关、机身声 `0`
- 四路静音、独听、推子与实时电平、机位启停、横竖节目窗口开关、录制启停（停止录制有二次确认）
- 切机震动反馈、屏幕常亮、断线自动重连、实时 Tally（主画面/小窗/布局状态）

## 安全说明

- 遥控服务只应监听局域网，端口默认 `47832`。**严禁**通过 frp 或路由器端口映射暴露到公网。
- 未开启「局域网遥控」开关时，Mac 端不监听任何端口，与旧版行为完全一致。

## 从源码构建

依赖 JDK 17 与 Android SDK（`platforms;android-34` + `build-tools;34.0.0`）。默认读取 `~/Library/Java/JDK17` 和 `~/Library/Android`，也可通过 `JAVA_HOME` / `ANDROID_HOME` 环境变量指定：

```bash
./build-apk.sh
```

产物输出在 `dist/DIT-Remote.apk`。首次构建若 `keystore/dit-remote.keystore` 不存在会自动生成自签名证书（默认口令 `ditremote123`）；如需覆盖安装旧包，请复用原来的 `keystore/`。
