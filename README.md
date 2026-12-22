# HGhub · 鸿蒙原生版

用自己的内容源浏览、搜索和播放视频。面向原生 HarmonyOS 手机和平板，使用 ArkUI、系统播放器和 Rust 插件运行库。独立适配项目，非上游官方发布。

**[下载未签名 HAP](https://github.com/727263/HGhub-Harmony/releases/latest)　·　[小白调试助手签名安装教程](docs/INSTALL.md)　·　[从源码构建](docs/BUILD.md)**

> 本项目只发布未签名的 ARM64 安装包。全新安装没有预置内容源，也不会自动下载插件。请自行导入可信的 HGhub HPP 协议 1 插件。

## 第一次使用

1. 打开[最新发布页](https://github.com/727263/HGhub-Harmony/releases/latest)，在 **Assets** 下载以 `-unsigned.hap` 结尾的文件，保留原后缀。
2. 按[安装教程](docs/INSTALL.md)登录自己的华为开发者账号、连接手机、选择 HAP，点 **「开始调试」** 完成签名和安装。已装过其他版本时，先核对原签名证书。
3. 打开 HGhub，点 **「添加内容源」**。选择本地 `.js` 文件，或用「插件网址」「粘贴代码」读取插件。核对列表，点「导入所选」，确认插件显示「使用中」。
4. 返回「发现」开始浏览。想切换、停用或更新插件，打开右下角「设置 → 添加与管理插件」。

## 功能与适配

| 功能 | 说明 |
| --- | --- |
| 浏览 | 推荐、分类、搜索、顶部下拉刷新、自动翻页。按插件提供的信息显示时长、发布时间与作者。 |
| 播放 | 选集、换线、断点续播和自动下一集。播放时保持亮屏，支持自动旋转和手动锁定方向。 |
| 布局 | 根据窗口宽度调整封面列数，适配阔屏直板和横屏；也可手选两列或三列。 |
| 本地数据 | 收藏与足迹按来源分别保存。移除内容源会移除该插件及其配置，保留收藏与进度。 |
| 网络 | 默认直连。需要时在「设置 → 网络与内容 → 网络代理」选择 VLESS 或 Hysteria 2，填入自己的节点。仅对本应用生效。 |

最低构建配置为 HarmonyOS 5.0.0（API 12），目标 SDK 26.0.1，发布包仅包含 `arm64-v8a`。这是工程兼容范围，未逐一验证所有机型与系统版本。插件能力取决于接口与运行环境；目前不提供 WebView 网页登录。

## 项目结构与许可

- `entry/src/main/ets`：页面、播放器和内容源管理。`entry/src/main/cpp`：ArkTS 与原生库之间的接口。
- `native/media-core`、`native/vendor`：媒体核心、HPP、QuickJS 和网络组件。`scripts`：原生构建、许可清单和本地测试工具。
- 原项目 [hichuv/HGhub](https://github.com/hichuv/HGhub) 的 MIT 声明见 [LICENSE](LICENSE)。**仓库包含非商业许可组件，根目录 MIT 不涵盖全部依赖或整个 HAP。**
- [HPP 运行库](native/vendor/hpp/LICENSE) 基于 [hghub-multi-source](https://github.com/leizhicheng00000/hghub-multi-source/tree/0bb7c1110f717d8b20f47fd0e0b4e619173ae4f3)，遵循 PolyForm Noncommercial 1.0.0。[适配说明](native/vendor/hpp/HARMONY-NOTES.md)。
- [xray-rust 0.12.0](native/vendor/xray-rust) 遵循 [MPL-2.0](native/vendor/xray-rust/LICENSE)。对应版本源码、修改和第三方通知随本仓库提供。
- [第三方许可与版权信息](entry/src/main/resources/rawfile/THIRD-PARTY-LICENSES.txt)也随安装包分发。

Required Notice: Copyright (c) 2026 HGhub contributors (https://github.com/Minireel/HGhub)
