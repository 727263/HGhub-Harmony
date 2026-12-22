cmake_minimum_required(VERSION 3.5.0)
project(hghub_native)
add_library(media_core STATIC IMPORTED)
set_target_properties(media_core PROPERTIES IMPORTED_LOCATION "${CMAKE_CURRENT_SOURCE_DIR}/../../../../native/media-core/target/aarch64-unknown-linux-ohos/release/libhghub_media.a")
add_library(entry SHARED bridge.cpp)
target_compile_features(entry PRIVATE cxx_std_17)
target_link_libraries(entry PUBLIC media_core libace_napi.z.so dl m)
# Only the N-API constructor registers this module. Hide archive symbols so
# LLD can discard unreferenced sections after Rust LTO.
target_compile_options(entry PRIVATE -Oz -ffunction-sections -fdata-sections -fvisibility=hidden -fvisibility-inlines-hidden)
target_link_options(entry PRIVATE -Wl,--exclude-libs,ALL -Wl,--gc-sections -Wl,--strip-all)
