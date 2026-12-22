# 从源码构建未签名 HAP

[首页](../README.md) · [签名安装](INSTALL.md)

下面是 Windows x64 构建步骤。使用 DevEco Studio 26.0.1（内含 HarmonyOS SDK 26.0.1.130、JBR、Node、ohpm 和 Hvigor）、Rust 1.99.1 与 rustup。主机需能编译 Rust 的 MSVC 目标，安装 Visual Studio C++ 桌面工具和 Windows SDK。建议将源码放在短的英文路径下。无需登录 DevEco 或配置自动签名。

## 1. 编译原生库

在 PowerShell 中运行，DevEco 安装目录不同则调整 `$devDir`。构建脚本会安装 OHOS Rust 目标，用 Cargo.lock 编译并复制 ARM64 静态库。第一次运行需要下载依赖。

```powershell
git clone https://github.com/727263/HGhub-Harmony.git D:\HGhub
Set-Location D:\HGhub
$devDir = 'C:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = Join-Path $devDir 'sdk'
$env:JAVA_HOME = Join-Path $devDir 'jbr'
$env:PATH = (Join-Path $devDir 'jbr\bin') + ';' + (Join-Path $devDir 'tools\node') + ';' + $env:PATH
& .\scripts\build-native.ps1 -NativeSdk (Join-Path $devDir 'sdk\default\openharmony\native')
```

## 2. 构建应用

确认上一步成功后，在同一窗口运行：

```powershell
& (Join-Path $devDir 'tools\ohpm\bin\ohpm.bat') install --all
& (Join-Path $devDir 'tools\node\node.exe') (Join-Path $devDir 'tools\hvigor\bin\hvigorw.js') --mode module -p product=default -p buildMode=release assembleHap --no-daemon
```

产物是 `entry/build/default/outputs/default/entry-default-unsigned.hap`。看到 `No signingConfig found` 符合预期，最终应显示 `BUILD SUCCESSFUL`。如果找不到 `libhghub_media.a`，先检查第 1 步的 Rust 构建是否完成。

## 3. 发布前检查

在未配置签名的干净检出目录中构建。`build-profile.json5` 是受版本控制的文件；不要提交 IDE 写入的本地签名配置。公开 HAP 的 `resources/rawfile/` 下仅保留两份许可文本。使用 Python 3.11 或更高版本检查：

```powershell
python scripts/check_release.py entry/build/default/outputs/default/entry-default-unsigned.hap
```

检查通过后将该文件命名为 `HGhub-Harmony-版本号-unsigned.hap`，与 SHA-256 校验文件一起上传至对应标签的 Release。仓库不提交二进制安装包、个人配置、调试证书或用户导入的内容源。

## 测试与依赖

```powershell
cargo test --locked --manifest-path native/vendor/hpp/Cargo.toml --lib --test rsa_crypto --test harmony_proxy
cargo test --locked --manifest-path native/media-core/Cargo.toml --lib
```

许可清单已随源码提供。更新依赖后，先准备完整的 Cargo 依赖缓存，再运行 `python scripts/license_inventory.py`，核对 `third-party/rust-dependencies.json` 和许可文本的差异。
