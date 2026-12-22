param([Parameter(Mandatory=$true)][string]$NativeSdk)
$ErrorActionPreference = 'Stop'
$taskRoot = Split-Path $PSScriptRoot -Parent
$clang = Join-Path $NativeSdk 'llvm/bin/clang.exe'
$sysroot = Join-Path $NativeSdk 'sysroot'
if (!(Test-Path -LiteralPath $clang) -or !(Test-Path -LiteralPath $sysroot)) { throw 'NativeSdk must contain llvm and sysroot' }
$env:OHOS_SDK_NATIVE = $NativeSdk
# Keep CMake/Ninja temporary files below Windows' legacy path length limit.
$env:CARGO_TARGET_DIR = Join-Path $env:LOCALAPPDATA 'HGhub/public-native'
# Keep local paths out of panic messages embedded in public binaries.
$rustFlags = @(
    "--remap-path-prefix=$taskRoot=/src",
    "--remap-path-prefix=$env:USERPROFILE=/home/builder"
)
$env:CARGO_ENCODED_RUSTFLAGS = $rustFlags -join [char]31
$env:CARGO_BUILD_JOBS = '8'
$env:PATH = (Join-Path $NativeSdk 'build-tools/cmake/bin') + ';' + (Join-Path $NativeSdk 'llvm/bin') + ';' + $env:PATH
$env:CMAKE_GENERATOR_aarch64_unknown_linux_ohos = 'Ninja'
$env:CMAKE_TOOLCHAIN_FILE_aarch64_unknown_linux_ohos = Join-Path $NativeSdk 'build/cmake/ohos.toolchain.cmake'
$nativeHome = $env:USERPROFILE.Replace('\', '/')
$pathMaps = '"-ffile-prefix-map=' + $env:USERPROFILE + '=/home/builder" "-ffile-prefix-map=' + $nativeHome + '=/home/builder"'
$wrapper = Join-Path $PSScriptRoot 'ohos-clang.cmd'
Set-Content -LiteralPath $wrapper -Encoding ascii -Value ('@"' + $clang + '" --target=aarch64-linux-ohos --sysroot="' + $sysroot + '" ' + $pathMaps + ' %*')
$env:CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER = $wrapper
$env:CC_aarch64_unknown_linux_ohos = $wrapper
$env:CXX_aarch64_unknown_linux_ohos = Join-Path $NativeSdk 'llvm/bin/clang++.exe'
$env:CFLAGS_aarch64_unknown_linux_ohos = '-Oz -ffunction-sections -fdata-sections -fvisibility=hidden'
# OHOS CMake selects its own Clang instead of the Cargo wrapper.
if ($nativeHome -notmatch '\s') {
    $env:CFLAGS_aarch64_unknown_linux_ohos += " -ffile-prefix-map=$nativeHome=/home/builder"
}
$env:AR_aarch64_unknown_linux_ohos = Join-Path $NativeSdk 'llvm/bin/llvm-ar.exe'
$env:LIBCLANG_PATH = Join-Path $NativeSdk 'llvm/bin'
$env:BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_ohos = '--target=aarch64-linux-ohos --sysroot="' + $sysroot + '"'
Push-Location (Join-Path $taskRoot 'native/media-core')
try {
    rustup target add aarch64-unknown-linux-ohos
    if ($LASTEXITCODE -ne 0) { throw 'Failed to install OHOS Rust target' }
    cargo build --release --locked --target aarch64-unknown-linux-ohos
    if ($LASTEXITCODE -ne 0) { throw 'Failed to build media core' }
    $dest = Join-Path $taskRoot 'native/media-core/target/aarch64-unknown-linux-ohos/release'
    New-Item -Path $dest -ItemType Directory -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $env:CARGO_TARGET_DIR 'aarch64-unknown-linux-ohos/release/libhghub_media.a') -Destination $dest -Force
} finally { Pop-Location }
