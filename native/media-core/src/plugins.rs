//! HarmonyOS adapter for the HPP runtime. All calls run on N-API workers.
use hghub_hpp::{capabilities::{Codec, MediaCapabilities, MediaFormat}, ipc, PluginManager};
use serde_json::{json, Value};
use std::{ffi::{CStr, CString}, os::raw::c_char, path::PathBuf, sync::{Arc, OnceLock}};

struct Host { runtime: tokio::runtime::Runtime, manager: Arc<PluginManager> }
static HOST: OnceLock<Result<Host, String>> = OnceLock::new();

fn open(root: &str) -> Result<Host, String> {
    let runtime = tokio::runtime::Builder::new_multi_thread().worker_threads(4).enable_all().build().map_err(|e| e.to_string())?;
    let path = PathBuf::from(root).join("hpp");
    // The UI restores the proxy from Harmony Asset Store before loading sources.
    // Do not bind the desktop plaintext preferences on this platform.
    let manager = Arc::new(PluginManager::open(path).map_err(|e| e.to_string())?);
    runtime.block_on(manager.configure_media(MediaCapabilities { codecs: vec![Codec::H264, Codec::Hevc], formats: vec![MediaFormat::Hls, MediaFormat::Progressive] })).map_err(|e| e.to_string())?;
    Ok(Host { runtime, manager })
}

fn request(root: &str, input: &str) -> Value {
    let host = match HOST.get_or_init(|| open(root)) { Ok(v) => v, Err(e) => return json!({"ok": false, "error": {"message": e}}) };
    let input: Value = match serde_json::from_str(input) { Ok(v) => v, Err(_) => return json!({"ok": false, "error": {"message": "请求格式无效"}}) };
    let result = host.runtime.block_on(ipc::dispatch(&host.manager, input["action"].as_str().unwrap_or("").into(), input["params"].clone()));
    match result { Ok(value) => json!({"ok": true, "value": value}), Err(error) => json!({"ok": false, "error": error}) }
}

/// Caller owns the returned string and must call hghub_string_free.
#[no_mangle]
pub unsafe extern "C" fn hghub_plugin_request(root: *const c_char, input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        if root.is_null() || input.is_null() { return json!({"ok": false, "error": {"message": "请求为空"}}); }
        let root = CStr::from_ptr(root).to_str().unwrap_or("");
        let input = CStr::from_ptr(input).to_str().unwrap_or("");
        request(root, input)
    }).unwrap_or_else(|_| json!({"ok": false, "error": {"message": "插件服务异常，请重新打开应用"}}));
    CString::new(result.to_string()).unwrap().into_raw()
}
#[no_mangle]
pub unsafe extern "C" fn hghub_string_free(text: *mut c_char) { if !text.is_null() { drop(CString::from_raw(text)); } }
