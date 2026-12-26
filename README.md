# 俄罗斯三城行程书 · iOS 原生 App（WKWebView 外壳）

把行程书网页（`index.html` + 图片 + 视频）打进一个 iOS App 里离线运行。
与安卓 APK、线上网页版功能一致：行程 / 交通 / 住宿 / 路线（帖子、滑图、视频）/ 工具（CBR 汇率、记账、小票照片）/ 我的，加**原生定时提醒**。

## 为什么是「本地 HTTP 服务 + WKWebView」

iOS 的 WKWebView 直接打开 `file://` 本地文件时**禁用 localStorage / IndexedDB**，记账、小票照片都存不住。
所以这里在 App 内起一个只读 HTTP 服务（`AssetHTTPServer.swift`，Network.framework，页面 + 图片 + 视频约 171 个文件，支持 Range/206 给视频拖动），
WKWebView 打开 `http://127.0.0.1:47823/index.html`：

- 固定端口 = 固定 origin → Web 存储（localStorage + IndexedDB）稳定持久，存在 App 自己的沙盒里，**卸载 App 才会清掉**；
- 只监听 `127.0.0.1`（仅本机可访问），不申请任何网络权限，全程离线；
- 资源从线上站点（带 sharecode）在构建时拉取进 App 包：`scripts/fetch_www.sh`。

## 目录

```
Sources/
  AppDelegate.swift        入口；挂通知代理
  SceneDelegate.swift      起本地 HTTP 服务 + 主窗口
  WebViewController.swift  WKWebView、TripNotify 桥注入、通知点击跳交通页、外链交系统浏览器
  AssetHTTPServer.swift    127.0.0.1 只读 HTTP（固定端口 47823/47824/47825，支持 Range）
  TripNotify.swift         UNUserNotificationCenter 排程 19 条本地通知（5 段交通 × 5h/3h/1h + 4 条值机）
Resources/
  Info.plist               场景配置、相册/相机用途说明、本地网络 ATS 例外、启动底色
  Assets.xcassets/         AppIcon（构建时生成）+ 启动底色 #F4F5F8
scripts/
  fetch_www.sh             拉取 index.html + 全部 img/video 到 ./www（默认取当前线上版）
  make_icon.py             生成 1024 图标（深蓝渐变 + 白字「俄」+ 白蓝红三色带）
  build_ios.sh             编译 Swift → TripBook.app → 签名 → dist/TripBook-unsigned.ipa
  publish.sh               CI 用：把 IPA / 日志推到 artifacts 分支
.github/workflows/ios.yml  GitHub Actions（macos-15）自动构建未签名 IPA
```

## 构建方式

### 1. GitHub Actions（不需要 Mac）

推送到 `main` 即自动触发（或网页上 Actions → ios-build → Run workflow）。
产物推在 `artifacts` 分支：
- `TripBook-unsigned.ipa`（未签名）
- `status.txt`（`result=ok|fail`、`commit=`、`size=`、`sha256=` + 日志尾巴）
- `build.log`

### 2. 任意一台 Mac（需要 Xcode）

```bash
bash scripts/fetch_www.sh      # 拉网页资源（已有 ./www 可跳过）
bash scripts/build_ios.sh      # 生成 dist/TripBook-unsigned.ipa
```

## 安装到 iPhone（未签名 IPA 需要自己签名）

- **Windows**：用 **Sideloadly** 或 **爱思助手**（IPA 签名），导入 `TripBook-unsigned.ipa`，填自己的 Apple ID 签名后连手机安装。
  - 免费 Apple ID：证书 7 天有效，到期需重新签名安装（数据不会丢，App 的本地存储还在）；
  - 付费 Apple 开发者账号（$99/年）：签名一年有效，可用 TestFlight。
  - iOS 16+ 需在 设置 → 隐私与安全性 → 开发者模式 里打开开发者模式并重启一次。
- **Mac**：Xcode 可用 `xcodegen` 生成工程打开，或用 Xcode 的 `Devices and Simulators` 安装重签后的 IPA。

## 说明

- iOS 没有安卓的"精确闹钟"权限，本地通知由系统按日期时间触发（`UNCalendarNotificationTrigger`），`status` 里 `exact` 恒为 `true`。
- App 在前台时由页面内横幅提醒，不重复弹系统通知；点通知打开 App 并切到交通页。
- 小票照片 `<input type="file" accept="image/*">` 由 WKWebView 弹系统菜单（拍照 / 相册 / 文件），需要 Info.plist 里的相册/相机用途说明。
- 行程书内容更新后：重新构建即可（`fetch_www.sh` 会拉最新线上版）。
