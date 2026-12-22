#include "napi/native_api.h"
#include <cstdint>
#include <string>
#include <memory>
extern "C" uint16_t hghub_media_start();
extern "C" char* hghub_plugin_request(const char*, const char*);
extern "C" void hghub_string_free(char*);
struct Job {
    napi_async_work work{};
    napi_deferred deferred{};
    std::string root, request, result;
};
static bool ReadString(napi_env env, napi_value value, std::string& out, size_t max) {
    napi_valuetype type;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_string) return false;
    size_t length{};
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length > max) return false;
    out.resize(length + 1);
    napi_get_value_string_utf8(env, value, out.data(), out.size(), &length);
    out.resize(length);
    return true;
}
static void Execute(napi_env, void* data) {
    auto* job = static_cast<Job*>(data);
    char* result = hghub_plugin_request(job->root.c_str(), job->request.c_str());
    if (result) { job->result = result; hghub_string_free(result); }
}
static void Complete(napi_env env, napi_status status, void* data) {
    std::unique_ptr<Job> job(static_cast<Job*>(data));
    napi_value value;
    if (status == napi_ok && !job->result.empty()) {
        napi_create_string_utf8(env, job->result.c_str(), job->result.size(), &value);
        napi_resolve_deferred(env, job->deferred, value);
    } else {
        napi_create_string_utf8(env, "插件服务执行失败", NAPI_AUTO_LENGTH, &value);
        napi_value error;
        napi_create_error(env, nullptr, value, &error);
        napi_reject_deferred(env, job->deferred, error);
    }
    napi_delete_async_work(env, job->work);
}
static napi_value Request(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto job = std::make_unique<Job>();
    if (argc != 2 || !ReadString(env, args[0], job->root, 4096) || !ReadString(env, args[1], job->request, 9 * 1024 * 1024)) {
        napi_throw_type_error(env, nullptr, "Invalid plugin request"); return nullptr;
    }
    napi_value promise, name;
    napi_create_promise(env, &job->deferred, &promise);
    napi_create_string_utf8(env, "HGhubHPP", NAPI_AUTO_LENGTH, &name);
    napi_create_async_work(env, nullptr, name, Execute, Complete, job.get(), &job->work);
    napi_queue_async_work(env, job->work);
    job.release();
    return promise;
}
static napi_value Start(napi_env env, napi_callback_info info) {
    const auto port = hghub_media_start();
    if (!port) { napi_throw_error(env, nullptr, "Media service startup failed"); return nullptr; }
    napi_value value;
    napi_create_uint32(env, port, &value);
    return value;
}
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] = {
        {"start", nullptr, Start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"request", nullptr, Request, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, 2, properties);
    return exports;
}
static napi_module module = {1, 0, nullptr, Init, "entry", nullptr, {0}};
extern "C" __attribute__((constructor)) void RegisterModule() { napi_module_register(&module); }
