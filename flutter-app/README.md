# V1ewMaaPetit · 双端构建

本目录包含共享 Dart 代码、Windows 原生桥、Android 前台服务与通知组件。Windows 2.2.7 构建 18，安卓 2.2.6 构建 17。以下命令均在仓库根目录使用 PowerShell 执行。

## 开发环境

使用 Flutter 3.47.7、Dart 3.13.5。将 Flutter 的 bin 目录放入 PATH。依赖版本保存在 pubspec.lock 中。

```powershell
Push-Location flutter-app
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
Pop-Location
```

## Windows x64

安装 Visual Studio 的 C++ 桌面开发工作负载、Windows SDK、MSVC 运行库、CMake和 NSIS 3。

```powershell
.\desktop-app\build.ps1
```

输出 `desktop-app/dist/V1ewMaaPetit.exe`。默认请求管理员权限。社区构建将 DPAPI 加密的配置保存在 `%LOCALAPPDATA%\V1ewMaaPetitCommunity`，不读取其他版本的登录数据。默认服务器为 `http://127.0.0.1:8787`。添加秘钥时可改为自建服务器的 HTTPS 地址。

## Android

安装 JDK 21、Android SDK 36、Build Tools 36.0.0、NDK 28.2.13676358。配置 JAVA_HOME 和 ANDROID_HOME，使用项目提供的 Gradle Wrapper。

```powershell
.\mobile-app\build-apk.ps1 -Site https://fish.example.org
```

输出 `mobile-app/dist/V1ewMaaPetit.apk`，包名 `org.v1ewmaapetit.community`。请把示例域名换成手机能访问的自建站，也可在应用内填写。手机端的 127.0.0.1 指手机本机。开启常驻监控前，请允许通知和所需的后台活动。

默认使用本机开发签名。正式分发前同时设置环境变量 `VMP_ANDROID_KEYSTORE`、`VMP_ANDROID_KEY_ALIAS`、`VMP_ANDROID_STORE_PASSWORD`、`VMP_ANDROID_KEY_PASSWORD`，在安全的构建环境中提供签名文件。覆盖安装需要相同包名和签名。

## 构建配置

两个入口都接受 `-Site https://fish.example.org`，填写站点根地址即可。缓存齐全时可用 `-Offline`。更新清单、安装包和校验值来自用户所选站点，请只安装可信运营者提供的文件。客户端只会把秘钥提交到用户选择的服务器。修改版可通过 Dart 编译参数 `VMP_SOURCE_URL` 指向对应源码。
