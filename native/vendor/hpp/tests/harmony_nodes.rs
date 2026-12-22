//! Optional integration test. Run via scripts/test-nodes.py against isolated local Xray inbounds.
use hghub_hpp::{ipc, proxy, PluginManager};
use serde_json::json;
use std::sync::Arc;

#[tokio::test(flavor = "multi_thread", worker_threads = 3)]
#[ignore = "requires local Xray fixtures from scripts/test-nodes.py"]
async fn protocol_interop() {
    let dir = tempfile::tempdir().unwrap();
    let manager = Arc::new(PluginManager::open(dir.path().into()).unwrap());
    let cases: serde_json::Value =
        serde_json::from_str(&std::env::var("HGHUB_TEST_FIXTURES").unwrap()).unwrap();
    for item in cases.as_array().unwrap() {
        let mode = item["mode"].as_str().unwrap();
        let params =
            json!({"mode":mode,"url":item["url"],"target":"http://fixture.invalid/generate_204"});
        let before = proxy::generation();
        let response = ipc::dispatch(&manager, "proxy.test".into(), params.clone())
            .await
            .unwrap();
        println!("{} probe: {}", item["name"], response);
        assert!(before == proxy::generation());
        assert_eq!(response["ok"], item["ok"]);
        if item["ok"] == true {
            ipc::dispatch(&manager, "proxy.apply".into(), params)
                .await
                .unwrap();
            assert_ne!(before, proxy::generation());
            let saved = proxy::generation();
            let bad = json!({"mode":mode,"url":"invalid"});
            assert!(ipc::dispatch(&manager, "proxy.apply".into(), bad)
                .await
                .is_err());
            assert_eq!(saved, proxy::generation());
            ipc::dispatch(&manager, "proxy.networkChanged".into(), json!({}))
                .await
                .unwrap();
            assert_ne!(saved, proxy::generation());
            let reply = proxy::probe_active("http://fixture.invalid/generate_204")
                .await
                .unwrap();
            assert_eq!(reply["status"], 204);
        }
    }
    ipc::dispatch(&manager, "proxy.apply".into(), json!({"mode":"off"}))
        .await
        .unwrap();
    assert!(!dir.path().join("proxy.json").exists());
}
