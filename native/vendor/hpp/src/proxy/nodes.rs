//! Import only a single outbound. Never accept a TUN, routing rules or listeners from the user.
use super::{dial, session, Config};
use serde_json::{json, Value};
use tokio::sync::Mutex;
use uuid::Uuid;
use xray_config::profile_import::{import_profile, ImportError, ProfileFormat};
use xray_core_rs::{Core, RuntimeLogger};

static ACTIVE: Mutex<Option<Node>> = Mutex::const_new(None);
const INVALID: &str = "节点链接无效，请复制完整的客户端分享链接";
const START_FAILED: &str = "无法启动应用内代理，请重新打开 HGhub";

pub(crate) fn is_node(mode: &str) -> bool {
    matches!(mode, "vless" | "hy2")
}

struct Plan {
    core: Core,
    password: String,
    server: String,
    tcp: Option<u16>,
    label: &'static str,
}

fn parse(mode: &str, link: &str) -> Result<Plan, String> {
    let link = link.trim();
    if link.len() > 4096 || link.chars().any(char::is_control) {
        return Err("请只粘贴一个节点，长度不超过 4096 字节".into());
    }
    let link = link.split('#').next().ok_or(INVALID)?;
    let format = match mode {
        "vless" => ProfileFormat::Vless,
        "hy2" => ProfileFormat::Hysteria2,
        _ => return Err("未知节点类型".into()),
    };
    let imported = import_profile(format, link, None, &[]).map_err(|e| match e {
        ImportError::Duplicate => "分享链接中有重复参数".into(),
        ImportError::UnsupportedParameter(key) => format!("分享链接的 {key} 参数不受支持"),
        ImportError::Unsupported if mode == "hy2" => {
            "请检查 Hysteria 2 参数；自签证书需要 pinSHA256，不能只设置 insecure=1".into()
        }
        _ if mode == "vless" => "请检查 VLESS 链接的地址、端口、ID、SNI、公钥和短 ID".into(),
        _ => String::from(INVALID),
    })?;
    let tree: Value = serde_json::from_str(&imported.config_json).map_err(|_| INVALID)?;
    let outbound = &tree["outbounds"][0];
    let stream = &outbound["streamSettings"];
    let (tcp, label) = if mode == "vless" {
        if !matches!(stream["network"].as_str().unwrap_or("tcp"), "tcp" | "raw")
            || stream["security"] != "reality"
        {
            return Err("VLESS 请选择 TCP（RAW）+ REALITY 节点".into());
        }
        let peer = &outbound["settings"]["vnext"][0];
        let vision = peer["users"][0]["flow"]
            .as_str()
            .is_some_and(|s| s.starts_with("xtls-rprx-vision"));
        let port = u16::try_from(peer["port"].as_u64().ok_or(INVALID)?).map_err(|_| INVALID)?;
        (
            Some(port),
            if vision {
                "TCP · REALITY · Vision"
            } else {
                "TCP · REALITY"
            },
        )
    } else {
        (None, "Hysteria 2 · QUIC / UDP")
    };
    // Only authenticated, ephemeral loopback connections; no system VPN.
    let password = Uuid::new_v4().simple().to_string();
    let cfg = json!({
        "inbounds":[{"tag":"app","protocol":"socks","listen":"127.0.0.1","port":0,
            "settings":{"auth":"password","udp":false,"accounts":[{"user":"app","pass":password}]}}],
        "outbounds":[outbound],
        "routing":{"domainStrategy":"AsIs","rules":[]}
    });
    let parsed = xray_config::parse_xray_json(&cfg.to_string()).map_err(|_| INVALID)?;
    let mut core = Core::new(parsed.config).map_err(|_| START_FAILED)?;
    core.set_runtime_logger(RuntimeLogger::disabled());
    Ok(Plan {
        core,
        password,
        server: imported.server_address,
        tcp,
        label,
    })
}

struct Node {
    core: Core,
    route: Config,
}

impl Plan {
    async fn start(mut self) -> Result<Node, String> {
        if self.core.start().await.is_err() {
            let _ = self.core.stop().await;
            return Err(START_FAILED.into());
        }
        let Some(addr) = self
            .core
            .inbound_addr(Some("app"))
            .filter(|a| a.ip().is_loopback())
        else {
            let _ = self.core.stop().await;
            return Err(START_FAILED.into());
        };
        let route = match Config::loopback(addr, &self.password) {
            Ok(config) => config,
            Err(e) => {
                let _ = self.core.stop().await;
                return Err(e);
            }
        };
        Ok(Node {
            core: self.core,
            route,
        })
    }
}

pub async fn configure(mode: &str, link: &str, apply: bool) -> Result<Value, String> {
    let plan = if is_node(mode) {
        Some(parse(mode, link)?)
    } else if mode == "off" && link.is_empty() {
        None
    } else {
        return Err("代理仅支持 VLESS 或 Hysteria 2".into());
    };
    if !apply {
        return Ok(json!(true));
    }
    let mut active = ACTIVE.lock().await;
    let mut next = match plan {
        Some(plan) => Some(plan.start().await?),
        None => None,
    };
    let result = session(next.as_ref().map(|n| n.route.clone()).unwrap_or_default());
    if result.is_ok() {
        std::mem::swap(&mut *active, &mut next);
    }
    drop(active);
    if let Some(mut old) = next {
        let _ = old.core.stop().await;
    }
    result
}

pub async fn path(mode: &str, link: &str) -> Result<Value, String> {
    let plan = parse(mode, link)?;
    let (direct, (tcp, ms)) = tokio::join!(dial("223.5.5.5", 443), async {
        let Some(port) = plan.tcp else { return ("", 0) };
        let start = std::time::Instant::now();
        let status = dial(&plan.server, port)
            .await
            .map_or_else(|e| e, |_| "可达");
        (status, start.elapsed().as_millis() as u64)
    });
    Ok(
        json!({"direct":direct.map_or_else(|e|e,|_|"可达"),"tcp":tcp,"ms":ms,
              "protocol":plan.label}),
    )
}

pub async fn test(mode: &str, link: &str, target: &str) -> Result<Value, String> {
    let mut node = parse(mode, link)?.start().await?;
    let result = super::probe(&node.route, target).await;
    let _ = node.core.stop().await;
    let mut probe = result?;
    if probe["ok"] != true && probe["status"].is_null() {
        probe["error"] = json!(if mode == "hy2" {
            "未完成访问，请检查 UDP、认证和证书"
        } else {
            "未完成访问，请检查 REALITY、Flow 和节点出口"
        });
    }
    Ok(probe)
}

pub async fn network_changed() -> Value {
    if let Some(node) = ACTIVE.lock().await.as_ref() {
        node.core.rebind_hysteria();
        node.core.rebind_quic();
        super::GENERATION.fetch_add(1, std::sync::atomic::Ordering::AcqRel);
    }
    json!(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    const LINK:&str="vless://6c027102-b0fb-4e85-a77c-9a0a8607101b@192.0.2.10:443?type=tcp&encryption=none&security=reality&pbk=kZ4NDkIZkxCcdw0iPsMfsjun8jdTfh4ngEuPlJ4yUY8&fp=chrome&sni=example.com&sid=6a75829e&spx=%2F&headerType=none";
    #[tokio::test]
    async fn import_3x_ui_and_hy2() {
        assert_eq!(parse("vless", LINK).unwrap().tcp, Some(443));
        let vision = format!("{LINK}&flow=xtls-rprx-vision#中文 备注");
        assert!(parse("vless", &vision).unwrap().label.contains("Vision"));
        assert!(parse("vless", &LINK.replace("type=tcp", "type=raw")).is_ok());
        for link in [
            "hy2://u%3Ap@example.org:444?sni=example.org",
            "hysteria2://abc@example.org:443/?obfs=salamander&obfs-password=123456",
        ] {
            assert!(parse("hy2", link).unwrap().tcp.is_none());
        }
        for invalid in [
            LINK.replace("reality", "none"),
            LINK.replace("&pbk=", "&unknown="),
            format!("{LINK}&flow=wrong"),
            format!("{LINK}\n{LINK}"),
        ] {
            let Err(msg) = parse("vless", &invalid) else {
                panic!("invalid link accepted")
            };
            assert!(!msg.contains("6c027102"));
        }
        assert!(parse("hy2", "hy2://secret@example.org:443?insecure=1").is_err());
        assert!(parse("hy2", LINK).is_err());
    }
    #[tokio::test]
    async fn private_listener_requires_authentication_and_stops() {
        let mut node = parse("vless", LINK).unwrap().start().await.unwrap();
        let local = node.route.local.as_deref().unwrap();
        assert!(!local.contains("6c027102"));
        let url = url::Url::parse(local).unwrap();
        let addr = ("127.0.0.1", url.port().unwrap());
        let mut stream = tokio::net::TcpStream::connect(addr).await.unwrap();
        stream.write_all(&[5, 1, 0]).await.unwrap();
        let mut response = [0u8; 2];
        stream.read_exact(&mut response).await.unwrap();
        assert_eq!(response, [5, 255]);
        drop(stream);
        node.core.stop().await.unwrap();
        assert!(tokio::net::TcpStream::connect(addr).await.is_err());
    }
}
