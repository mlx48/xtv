# xtv for iOS（源码）

原生 SwiftUI 版：站点浏览 / 搜索 / 详情 / 选集 / AVPlayer 播放 / 弹幕层（Canvas 逐帧）。
**不内置任何源**，第一次打开是空壳，需要自己加 TVBox JSON 配置地址与 danmu_api 弹幕接口。

## 为什么这里是源码而不是 ipa

iOS 应用只能用 Xcode 编译，而这台机器只装了 CommandLineTools（`xcodebuild` 直接报
"requires Xcode"）。所以先把工程和代码写到能直接编的状态，装好 Xcode 后两条命令出包：

```bash
brew install xcodegen
cd ios && ./build.sh ipa
```

产物：`ios/build/Build/Products/Release-iphoneos/xtv.app` 与
`ios/build/xtv-0.0.1-unsigned.ipa`（未签名，用 Sideloadly / AltStore 自签安装，
免费 Apple ID 7 天有效期；有开发者账号就改成你自己的 Team 走正常签名）。

## 触屏与屏幕适配

- 海报网格用 `.adaptive(minimum: 104)`，手机竖屏 3 列、横屏/ iPad 自动多列，不用手调。
- 选集每格最小 40pt 高、按钮整块可点，避免小格子点不准。
- 单击显隐控制条、双击播放/暂停、横向拖动 ±10s、纵向拖动 ±30s、进度条可拖。
- 横屏已在 Info.plist 放开，iPad 四方向都支持；播放页隐藏状态栏做真全屏。
- 字号上限 72（再大就挡画面），弹幕区域按「视频画面」算而不是窗口，所以上下黑边里也能出弹幕。

## 与其它端的关系

| 端 | 解析能力 | 说明 |
| --- | --- | --- |
| macOS | 全量（内置 Java 引擎 xtvd） | 支持 jar 加密源 |
| Docker / Windows | 全量（打包 JRE + xtvd.jar） | 浏览器访问，局域网可多人用 |
| Android / iOS | JSON 采集源 | 手机端跑不了 Java 引擎，jar 源会提示不支持 |

同一个源地址在四端都能加；`csp_` 开头的加密源目前只有桌面端能跑。