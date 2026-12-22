//! App-local upstream proxy preferences. WebView loopback routing is separate.
//! Required Notice: Copyright (c) 2026 HGhubX contributors (https://github.com/zxsos/HGhubX)
//! Adapted under PolyForm Noncommercial 1.0.0; see the root LICENSE for terms.
//! Adopted from zhujinrun/HGhubX, with atomic state/persistence and URL validation.

pub(crate) mod nodes;
use once_cell::sync::Lazy;
use serde_json::{json, Value};
use std::sync::{
    atomic::{AtomicU64, Ordering},
    RwLock,
};

// Only the embedded node runtime can supply a route. No user URL, OS proxy,
// environment variable or disk configuration is accepted at this boundary.
#[derive(Clone, Default, PartialEq, Eq)]
pub(crate) struct Config {
    local: Option<String>,
}
impl Config {
    fn loopback(addr: std::net::SocketAddr, password: &str) -> Result<Self, String> {
        if !addr.ip().is_loopback() || addr.port() == 0 {
            return Err("节点监听地址无效".into());
        }
        let uri = format!("socks5h://app:{password}@{addr}");
        reqwest::Proxy::all(&uri).map_err(|_| "节点本地通道无效")?;
        Ok(Self { local: Some(uri) })
    }
    pub(crate) async fn route(
        &self,
        builder: reqwest::ClientBuilder,
        target: &url::Url,
        strict: bool,
    ) -> Result<reqwest::ClientBuilder, String> {
        let builder = builder.no_proxy();
        if let Some(uri) = &self.local {
            return Ok(builder.proxy(reqwest::Proxy::all(uri).map_err(|_| "节点本地通道无效")?));
        }
        let addrs = crate::network_policy::resolve_target(target, strict).await?;
        Ok(builder.resolve_to_addrs(target.host_str().ok_or("缺少主机名")?, &addrs))
    }
}

static GENERATION: AtomicU64 = AtomicU64::new(0);
pub fn generation() -> u64 {
    GENERATION.load(Ordering::Acquire)
}
static STATE: Lazy<RwLock<Config>> = Lazy::new(|| RwLock::new(Config::default()));

pub(crate) fn snapshot() -> Config {
    STATE.read().unwrap_or_else(|e| e.into_inner()).clone()
}
fn session(next: Config) -> Result<Value, String> {
    let mut state = STATE.write().map_err(|_| "无法应用代理设置")?;
    if *state != next {
        *state = next;
        GENERATION.fetch_add(1, Ordering::AcqRel);
    }
    Ok(json!(true))
}

// The connectivity check never changes the effective proxy and returns only
// fixed status labels. The endpoint test stops before sending credentials.
fn dial_error(err: std::io::Error) -> &'static str {
    use std::io::ErrorKind::*;
    match err.kind() {
        PermissionDenied => "系统拒绝联网",
        NetworkUnreachable | HostUnreachable => "无可用路由",
        ConnectionRefused => "连接被拒绝",
        ConnectionReset | ConnectionAborted => "连接被重置",
        TimedOut => "连接超时",
        _ => "无法建立连接",
    }
}

async fn dial(host: &str, port: u16) -> Result<tokio::net::TcpStream, &'static str> {
    use tokio::time::{timeout, Duration};
    let deadline = Duration::from_secs(6);
    let addresses = timeout(
        Duration::from_secs(3),
        tokio::net::lookup_host((host, port)),
    )
    .await
    .map_err(|_| "域名解析超时")?
    .map_err(|_| "域名解析失败")?
    .collect::<Vec<_>>();
    if addresses.is_empty() {
        return Err("无可用地址");
    }
    timeout(
        deadline,
        tokio::net::TcpStream::connect(addresses.as_slice()),
    )
    .await
    .map_err(|_| "连接超时")?
    .map_err(dial_error)
}

pub(crate) fn connection_error(error: &reqwest::Error) -> &'static str {
    use std::error::Error;
    // reqwest wraps the SOCKS transport. Never expose arbitrary source strings:
    // these may contain a proxy URI, target name or authorization information.
    let mut cause = error.source();
    while let Some(e) = cause {
        let msg = e.to_string();
        if msg.contains("invalid peer certificate") || msg.contains("certificate verify failed") {
            return "网站证书校验失败";
        }
        if let Some(io) = e.downcast_ref::<std::io::Error>() {
            if io.kind() == std::io::ErrorKind::PermissionDenied {
                return "系统拒绝联网";
            }
        }
        cause = e.source();
    }
    if error.is_timeout() {
        "连接超时，请检查代理与网络"
    } else if error.is_connect() {
        "无法连接节点或目标服务器，请检查当前网络"
    } else if error.is_body() || error.is_decode() {
        "服务器响应读取失败"
    } else {
        "HTTP 请求失败"
    }
}

pub async fn probe_active(target: &str) -> Result<Value, String> {
    probe(&snapshot(), target).await
}

pub(crate) async fn probe(config: &Config, target: &str) -> Result<Value, String> {
    let strict = crate::network_policy::strict_security();
    let mut target = crate::network_policy::parse_target_with_mode(target, strict)?;
    // A redirect or login page is not a valid 204 connectivity response.
    let require_204 = target.path() == "/generate_204";
    let started = std::time::Instant::now();
    let result = tokio::time::timeout(std::time::Duration::from_secs(12), async {
        for hop in 0..=5 {
            let builder = reqwest::Client::builder().redirect(reqwest::redirect::Policy::none())
                .connect_timeout(std::time::Duration::from_secs(8));
            let client = config.route(builder, &target, strict).await?.build().map_err(|_| "无法创建 HTTP 客户端")?;
            let response = client.get(target.clone()).send().await.map_err(|e| connection_error(&e))?;
            if !require_204 && response.status().is_redirection() && hop < 5 {
                if let Some(location) = response.headers().get("location").and_then(|s|s.to_str().ok()) {
                    target = crate::network_policy::redirect_target_with_mode(&target, location, strict)?;
                    continue;
                }
            }
            let status = response.status().as_u16();
            if require_204 && status != 204 {
                return Ok(json!({"ok":false,"status":status,"error":format!("返回 HTTP {status}，预期 204")}));
            }
            return Ok::<_,String>(json!({"ok":response.status().is_success(),"status":status,"error":if response.status().is_success(){String::new()}else{format!("已连接，服务器返回 HTTP {status}")}}));
        }
        Err("重定向次数过多".into())
    }).await;
    let mut value = match result {
        Ok(Ok(value)) => value,
        Ok(Err(error)) => json!({"ok":false,"error":error}),
        Err(_) => json!({"ok":false,"error":"连接测试超时（12 秒）"}),
    };
    value["ms"] = json!(started.elapsed().as_millis() as u64);
    Ok(value)
}
