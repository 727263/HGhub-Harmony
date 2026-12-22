use hghub_hpp::{ipc, proxy, PluginManager};
use serde_json::json;
use std::sync::Arc;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

async fn read_headers(s: &mut TcpStream) -> String {
    let mut bytes = vec![];
    while !bytes.ends_with(b"\r\n\r\n") {
        assert!(bytes.len() < 8192);
        bytes.push(s.read_u8().await.unwrap());
    }
    String::from_utf8(bytes).unwrap().to_lowercase()
}

#[tokio::test]
async fn manual_proxies_are_not_exposed_or_persisted() {
    let dir = tempfile::tempdir().unwrap();
    let manager = Arc::new(PluginManager::open(dir.path().into()).unwrap());
    let before = proxy::generation();
    for mode in ["custom", "http", "socks5", "system", "off", "vless", "hy2"] {
        for scheme in ["http", "socks5h"] {
            for action in [
                "proxy.validate",
                "proxy.apply",
                "proxy.path",
                "proxy.set",
                "proxy.test",
            ] {
                let args = json!({"mode":mode,"url":format!("{scheme}://127.0.0.1:1111"),"target":"https://fixture.invalid/generate_204"});
                assert!(
                    ipc::dispatch(&manager, action.into(), args).await.is_err(),
                    "{action} {mode}"
                );
            }
        }
    }
    assert_eq!(before, proxy::generation());
    assert!(!dir.path().join("proxy.json").exists());
    assert!(
        ipc::dispatch(&manager, "proxy.apply".into(), json!({"mode":"off"}))
            .await
            .is_ok()
    );
}

#[tokio::test]
async fn connectivity_probe_rejects_login_pages_and_redirects() {
    // Local origin only, using the explicit test network policy.
    let dir = tempfile::tempdir().unwrap();
    hghub_hpp::network_policy::bind_security(dir.path());
    hghub_hpp::network_policy::set_strict_security(false).unwrap();
    for status in [204u16, 200, 302] {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let job = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            assert!(read_headers(&mut socket)
                .await
                .starts_with("get /generate_204 "));
            let response = format!("HTTP/1.1 {status} Test\r\nLocation: http://portal.invalid/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            socket.write_all(response.as_bytes()).await.unwrap();
        });
        let result = proxy::probe_active(&format!("http://{address}/generate_204"))
            .await
            .unwrap();
        job.await.unwrap();
        assert_eq!(result["status"], status);
        assert_eq!(result["ok"], status == 204);
    }
}
