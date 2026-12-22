use axum::{body::Body, extract::{Path, Query, State}, http::{HeaderMap, StatusCode}, response::Response, routing::get, Router};
use serde::Deserialize;
use std::sync::{Mutex, OnceLock};
use url::Url;
mod plugins;
#[derive(Clone)]
struct Service { client: reqwest::Client, origin: String }
#[derive(Deserialize)]
struct Target { u: String }
static PORT: OnceLock<u16> = OnceLock::new();
static START: Mutex<()> = Mutex::new(());
fn valid(target: &str) -> Result<Url, String> {
    let u = Url::parse(target).map_err(|e| e.to_string())?;
    if !matches!(u.scheme(), "http" | "https") || u.host_str().is_none() || !u.username().is_empty() || u.password().is_some() { return Err("invalid media URL".into()); }
    Ok(u)
}
fn proxy(base: &Url, target: &str, origin: &str, nested: bool) -> Result<String, String> {
    let resolved = base.join(target).map_err(|e| e.to_string())?;
    valid(resolved.as_str())?;
    let mut out = Url::parse(&format!("{origin}/{}", if nested { "hls" } else { "seg" })).unwrap();
    out.query_pairs_mut().append_pair("u", resolved.as_str());
    Ok(out.into())
}
fn rewrite(text: &str, base: &Url, origin: &str) -> Result<String, String> {
    if !text.trim_start_matches('\u{feff}').trim_start().starts_with("#EXTM3U") { return Err("not an HLS playlist".into()); }
    let mut out = String::new();
    let mut variant = false;
    for line in text.lines().map(str::trim) {
        if line.starts_with('#') {
            let mut edited = line.to_string();
            if let Some(start) = line.find("URI=\"") {
                let begin = start + 5;
                let end = line[begin..].find('"').ok_or("unterminated URI")? + begin;
                let nested = line.starts_with("#EXT-X-MEDIA:") || line.starts_with("#EXT-X-I-FRAME-STREAM-INF:") || line.starts_with("#EXT-X-RENDITION-REPORT:");
                edited.replace_range(begin..end, &proxy(base, &line[begin..end], origin, nested)?);
            }
            variant = variant || line.starts_with("#EXT-X-STREAM-INF:");
            out.push_str(&edited);
        } else if !line.is_empty() {
            let nested = variant || base.join(line).map_err(|e| e.to_string())?.path().to_ascii_lowercase().ends_with(".m3u8");
            out.push_str(&proxy(base, line, origin, nested)?);
            variant = false;
        }
        out.push('\n');
    }
    Ok(out)
}
async fn media(State(s): State<Service>, Path(route): Path<String>, Query(q): Query<Target>, headers: HeaderMap) -> Result<Response, (StatusCode, String)> {
    let fail = |e: String| (StatusCode::BAD_GATEWAY, e);
    if route != "hls" && route != "seg" { return Err((StatusCode::NOT_FOUND, "unknown route".into())); }
    let url = valid(&q.u).map_err(|e| (StatusCode::BAD_REQUEST, e))?;
    let mut request = s.client.get(url);
    for key in ["range", "if-range"] { if let Some(value) = headers.get(key) { request = request.header(key, value); } }
    let response = request.send().await.map_err(|e| fail(e.to_string()))?;
    let status = response.status();
    if !status.is_success() && status != StatusCode::RANGE_NOT_SATISFIABLE { return Err(fail(format!("upstream HTTP {status}"))); }
    if route == "hls" && status.is_success() {
        let base = response.url().clone();
        let text = response.text().await.map_err(|e| fail(e.to_string()))?;
        let body = rewrite(&text, &base, &s.origin).map_err(fail)?;
        return Ok(Response::builder().header("Content-Type", "application/vnd.apple.mpegurl").header("Cache-Control", "no-store").body(Body::from(body)).unwrap());
    }
    let mut builder = Response::builder().status(status);
    for key in ["content-type", "content-length", "content-range", "accept-ranges"] { if let Some(value) = response.headers().get(key) { builder = builder.header(key, value); } }
    Ok(builder.body(Body::from_stream(response.bytes_stream())).unwrap())
}
#[no_mangle]
pub extern "C" fn hghub_media_start() -> u16 {
    let Ok(_guard) = START.lock() else { return 0; };
    if let Some(port) = PORT.get() { return *port; }
    let result = (|| -> Result<u16, Box<dyn std::error::Error>> {
        let listener = std::net::TcpListener::bind("127.0.0.1:0")?;
        listener.set_nonblocking(true)?;
        let port = listener.local_addr()?.port();
        let runtime = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build()?;
        let client = reqwest::Client::builder().connect_timeout(std::time::Duration::from_secs(10)).timeout(std::time::Duration::from_secs(60)).build()?;
        std::thread::Builder::new().name("hghub-media".into()).spawn(move || runtime.block_on(async move {
            let listener = tokio::net::TcpListener::from_std(listener).expect("valid listener");
            let service = Service { client, origin: format!("http://127.0.0.1:{port}") };
            if let Err(e) = axum::serve(listener, Router::new().route("/{route}", get(media)).with_state(service)).await { eprintln!("media server: {e}"); }
        }))?;
        Ok(port)
    })();
    match result { Ok(port) => { let _ = PORT.set(port); port }, Err(e) => { eprintln!("media startup: {e}"); 0 } }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn http_range_is_forwarded_and_streamed() {
        use std::io::{Read, Write};
        let upstream = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = upstream.local_addr().unwrap();
        let worker = std::thread::spawn(move || {
            let (mut stream, _) = upstream.accept().unwrap();
            stream.set_read_timeout(Some(std::time::Duration::from_secs(5))).unwrap();
            let mut request = Vec::new();
            loop {
                let mut byte = [0];
                stream.read_exact(&mut byte).unwrap();
                request.push(byte[0]);
                if request.ends_with(b"\r\n\r\n") { break; }
            }
            let text = String::from_utf8(request).unwrap().to_ascii_lowercase();
            assert!(text.contains("range: bytes=2-4"));
            assert!(!text.contains("referer:"));
            stream.write_all(b"HTTP/1.1 206 Partial Content\r\nContent-Length: 3\r\nContent-Range: bytes 2-4/10\r\nConnection: close\r\n\r\ncde").unwrap();
        });
        let port = hghub_media_start();
        assert_ne!(port, 0);
        assert_eq!(port, hghub_media_start());
        let runtime = tokio::runtime::Runtime::new().unwrap();
        runtime.block_on(async {
            let mut target = Url::parse(&format!("http://127.0.0.1:{port}/seg")).unwrap();
            target.query_pairs_mut().append_pair("u", &format!("http://{address}/clip.mp4"));
            let response = reqwest::Client::builder().no_proxy().build().unwrap().get(target).header("Range", "bytes=2-4").send().await.unwrap();
            assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
            assert_eq!(response.headers()["content-range"], "bytes 2-4/10");
            assert_eq!(response.text().await.unwrap(), "cde");
        });
        worker.join().unwrap();
    }
    #[test]
    fn master_and_audio_without_extension() {
        let base = Url::parse("https://cdn.example/r/master").unwrap();
        let r = rewrite("#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,URI=\"audio?a=1&b=2\"\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nvariant?id=2", &base, "http://127.0.0.1:123").unwrap();
        assert_eq!(r.matches("/hls?u=").count(), 2);
        assert!(r.contains("%26b%3D2"));
    }
    #[test]
    fn keys_maps_segments_and_ranges() {
        let base = Url::parse("https://cdn.example/r/a.m3u8").unwrap();
        let r = rewrite("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"../key\"\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXT-X-BYTERANGE:100@0\na.mp4", &base, "http://127.0.0.1:123").unwrap();
        assert_eq!(r.matches("/seg?u=").count(), 3);
        assert!(r.contains("#EXT-X-BYTERANGE:100@0"));
        assert!(r.contains("https%3A%2F%2Fcdn.example%2Fkey"));
    }
    #[test]
    fn rejects_invalid_content() {
        let base = Url::parse("https://cdn.example/a").unwrap();
        assert!(rewrite("<html>error</html>", &base, "http://localhost").is_err());
        assert!(rewrite("#EXTM3U\nfile:///etc/passwd", &base, "http://localhost").is_err());
    }
}
