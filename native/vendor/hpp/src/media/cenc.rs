// Copyright (c) 2026 HGhub Harmony contributors. SPDX-License-Identifier: MIT
//! Fixed-IV CENC support for ordinary MP4. All sample ranges are validated before mutation.
use crate::{PluginError, Result};
use iso_cenc::{decrypt_cenc, iv_from_8, Pattern};
use std::ops::Range;
#[derive(Clone, Debug)]
struct Atom { tag: [u8; 4], start: usize, body: usize, end: usize }
fn bad(message: &str) -> PluginError { PluginError::new("UNSUPPORTED", format!("CENC: {message}")) }
fn uint(data: &[u8], offset: usize, width: usize) -> Result<usize> {
    let end = offset.checked_add(width).ok_or_else(|| bad("integer overflow"))?;
    let bytes = data.get(offset..end).ok_or_else(|| bad("truncated integer"))?;
    let result = bytes.iter().fold(0u64, |n, byte| (n << 8) | u64::from(*byte));
    result.try_into().map_err(|_| bad("integer out of range"))
}
fn atoms(data: &[u8], region: Range<usize>) -> Result<Vec<Atom>> {
    let mut result = Vec::new(); let mut cursor = region.start;
    while cursor < region.end {
        if region.end - cursor < 8 { return Err(bad("incomplete atom header")); }
        let length = uint(data, cursor, 4)?;
        let header = if length == 1 { 16 } else { 8 };
        let length = match length { 0 => region.end - cursor, 1 => uint(data, cursor + 8, 8)?, n => n };
        let end = cursor.checked_add(length).filter(|end| *end <= region.end && length >= header).ok_or_else(|| bad("atom outside container"))?;
        let mut tag = [0; 4]; tag.copy_from_slice(&data[cursor + 4..cursor + 8]);
        result.push(Atom { tag, start: cursor, body: cursor + header, end }); cursor = end;
    }
    Ok(result)
}
fn descend(data: &[u8], atom: &Atom) -> Result<Vec<Atom>> { atoms(data, atom.body..atom.end) }
fn required(list: &[Atom], tag: &[u8; 4]) -> Result<Atom> {
    list.iter().find(|a| &a.tag == tag).cloned().ok_or_else(|| bad("missing required sample table"))
}
#[derive(Debug)]
struct Operation { range: Range<usize>, iv: [u8; 16] }
type Edit = (usize, [u8; 4]);
fn descriptions(data: &[u8], table: &Atom) -> Result<Vec<Edit>> {
    let entries = atoms(data, table.body + 8..table.end)?;
    if entries.len() != uint(data, table.body + 4, 4)? { return Err(bad("invalid description count")); }
    let mut edits = Vec::new();
    for entry in entries {
        let prefix = match &entry.tag { b"encv" => 78, b"enca" => 28, _ => continue };
        let inner = atoms(data, entry.body + prefix..entry.end)?;
        let info = required(&inner, b"sinf")?; let children = descend(data, &info)?;
        let original = required(&children, b"frma")?; let scheme = required(&children, b"schm")?;
        if data.get(scheme.body + 4..scheme.body + 8) != Some(b"cenc") { return Err(bad("only cenc AES-CTR is supported")); }
        let mut tag = [0; 4]; tag.copy_from_slice(data.get(original.body..original.body + 4).ok_or_else(|| bad("missing original format"))?);
        edits.extend([(entry.start + 4, tag), (info.start + 4, *b"free")]);
    }
    Ok(edits)
}
fn track_plan(data: &[u8], track: &Atom, mdats: &[Range<usize>]) -> Result<(Vec<Operation>, Vec<Edit>)> {
    let mdia = required(&descend(data, track)?, b"mdia")?;
    let minf = required(&descend(data, &mdia)?, b"minf")?;
    let stbl = required(&descend(data, &minf)?, b"stbl")?; let tables = descend(data, &stbl)?;
    let Some(senc) = tables.iter().find(|a| &a.tag == b"senc") else { return Ok((Vec::new(), Vec::new())); };
    if uint(data, senc.body, 4)? != 0 { return Err(bad("senc overrides and subsamples are not supported")); }
    let count = uint(data, senc.body + 4, 4)?;
    if count > 2_000_000 { return Err(bad("sample count exceeds limit")); }
    let saiz = required(&tables, b"saiz")?; let flags = uint(data, saiz.body, 4)?;
    let auxiliary = saiz.body + if flags & 1 == 1 { 12 } else { 4 };
    let iv_size = uint(data, auxiliary, 1)?;
    if ![8, 16].contains(&iv_size) || uint(data, auxiliary + 1, 4)? != count { return Err(bad("requires fixed 8 or 16 byte IVs")); }
    if senc.body + 8 + count * iv_size != senc.end { return Err(bad("invalid IV data length")); }
    let sizes = required(&tables, b"stsz")?; let fixed = uint(data, sizes.body + 4, 4)?;
    if uint(data, sizes.body + 8, 4)? != count || (fixed == 0 && sizes.body + 12 + count * 4 > sizes.end) { return Err(bad("inconsistent sample sizes")); }
    let stsc = required(&tables, b"stsc")?; let mapping_count = uint(data, stsc.body + 4, 4)?;
    if mapping_count == 0 || mapping_count > count || stsc.body + 8 + mapping_count * 12 > stsc.end { return Err(bad("invalid chunk mapping size")); }
    let mut mapping = Vec::new();
    for i in 0..mapping_count {
        let at = stsc.body + 8 + i * 12; let first = uint(data, at, 4)?; let n = uint(data, at + 4, 4)?;
        if n == 0 || uint(data, at + 8, 4)? == 0 || (i == 0 && first != 1) || mapping.last().is_some_and(|(last, _)| *last >= first) { return Err(bad("invalid chunk map")); }
        mapping.push((first, n));
    }
    let offsets = tables.iter().find(|a| matches!(&a.tag, b"stco" | b"co64")).ok_or_else(|| bad("missing chunk offsets"))?;
    let chunks = uint(data, offsets.body + 4, 4)?; let width = if &offsets.tag == b"co64" { 8 } else { 4 };
    if chunks > count || offsets.body + 8 + chunks * width > offsets.end { return Err(bad("invalid chunk offsets")); }
    let mut operations = Vec::with_capacity(count); let mut group = 0;
    for chunk in 0..chunks {
        while group + 1 < mapping.len() && mapping[group + 1].0 <= chunk + 1 { group += 1; }
        let mut offset = uint(data, offsets.body + 8 + chunk * width, width)?;
        for _ in 0..mapping[group].1 {
            let index = operations.len(); if index >= count { return Err(bad("too many samples in chunks")); }
            let size = if fixed > 0 { fixed } else { uint(data, sizes.body + 12 + index * 4, 4)? };
            let end = offset.checked_add(size).ok_or_else(|| bad("sample size overflow"))?;
            if !mdats.iter().any(|r| offset >= r.start && end <= r.end) { return Err(bad("sample outside mdat")); }
            let at = senc.body + 8 + index * iv_size; let mut iv = [0; 16];
            if iv_size == 8 { let mut short = [0; 8]; short.copy_from_slice(&data[at..at + 8]); iv = iv_from_8(&short); }
            else { iv.copy_from_slice(&data[at..at + 16]); }
            operations.push(Operation { range: offset..end, iv }); offset = end;
        }
    }
    if operations.len() != count { return Err(bad("incomplete sample mapping")); }
    let mut edits = descriptions(data, &required(&tables, b"stsd")?)?;
    if edits.is_empty() { return Err(bad("missing encryption description")); }
    for a in &tables {
        if matches!(&a.tag, b"senc" | b"saiz" | b"saio") || (matches!(&a.tag, b"sbgp" | b"sgpd") && data.get(a.body + 4..a.body + 8) == Some(b"seig")) { edits.push((a.start + 4, *b"free")); }
    }
    Ok((operations, edits))
}
pub(super) fn decrypt_mp4(data: &mut [u8], raw_key: &str) -> Result<usize> {
    if raw_key.len() != 32 || !raw_key.is_ascii() { return Err(bad("key must be 32 hexadecimal characters")); }
    let mut key = [0; 16];
    for (i, byte) in key.iter_mut().enumerate() { *byte = u8::from_str_radix(&raw_key[i * 2..i * 2 + 2], 16).map_err(|_| bad("invalid key format"))?; }
    let root = atoms(data, 0..data.len())?;
    let mdats = root.iter().filter(|a| &a.tag == b"mdat").map(|a| a.body..a.end).collect::<Vec<_>>();
    let moov = required(&root, b"moov")?; let nodes = descend(data, &moov)?;
    let tracks = nodes.iter().filter(|a| &a.tag == b"trak").collect::<Vec<_>>();
    if tracks.is_empty() || tracks.len() > 16 { return Err(bad("invalid track count")); }
    let mut operations = Vec::new(); let mut edits = Vec::new();
    for track in tracks { let (mut op, mut changes) = track_plan(data, track, &mdats)?; operations.append(&mut op); edits.append(&mut changes); }
    if operations.is_empty() { return Err(bad("no supported encrypted samples")); }
    let mut ranges = operations.iter().map(|op| op.range.clone()).collect::<Vec<_>>(); ranges.sort_unstable_by_key(|r| r.start);
    if ranges.windows(2).any(|pair| pair[0].end > pair[1].start) { return Err(bad("overlapping samples")); }
    for op in &operations { decrypt_cenc(&key, &op.iv, Pattern::NONE, &mut data[op.range.clone()], &[]).map_err(|_| bad("AES-CTR failed"))?; }
    for a in root.iter().chain(nodes.iter()).filter(|a| &a.tag == b"pssh") { edits.push((a.start + 4, *b"free")); }
    for (offset, tag) in edits { data[offset..offset + 4].copy_from_slice(&tag); }
    Ok(operations.len())
}
#[cfg(test)]
mod tests {
    use super::*;
    fn words(values: &[u32]) -> Vec<u8> { values.iter().flat_map(|n| n.to_be_bytes()).collect() }
    fn atom(tag: &[u8; 4], payload: Vec<u8>) -> Vec<u8> {
        let mut result = words(&[(payload.len() + 8) as u32]); result.extend(tag); result.extend(payload); result
    }
    fn fixture() -> (Vec<u8>, Vec<u8>) {
        let clear = (0..64).map(|n| n as u8).collect::<Vec<_>>(); let mut encrypted = clear.clone();
        iso_cenc::encrypt_cenc(&[9; 16], &iv_from_8(&[3; 8]), Pattern::NONE, &mut encrypted, &[]).unwrap();
        let mdat = atom(b"mdat", encrypted);
        let mut schm = words(&[0]); schm.extend(b"cenc"); schm.extend(words(&[65536]));
        let sinf = atom(b"sinf", [atom(b"frma", b"avc1".to_vec()), atom(b"schm", schm)].concat());
        let entry = atom(b"encv", [vec![0; 78], sinf].concat());
        let stbl = atom(b"stbl", [
            atom(b"stsd", [words(&[0, 1]), entry].concat()), atom(b"stsc", words(&[0, 1, 1, 1, 1])),
            atom(b"stsz", words(&[0, 64, 1])), atom(b"stco", words(&[0, 1, 8])),
            atom(b"senc", [words(&[0, 1]), vec![3; 8]].concat()),
            atom(b"saiz", [words(&[0]), vec![8], words(&[1])].concat())].concat());
        ([mdat, atom(b"moov", atom(b"trak", atom(b"mdia", atom(b"minf", stbl))))].concat(), clear)
    }
    #[test]
    fn clear_samples_keep_offsets_and_length() {
        let (mut file, clear) = fixture(); let length = file.len();
        assert_eq!(decrypt_mp4(&mut file, "09090909090909090909090909090909").unwrap(), 1);
        assert_eq!(&file[8..72], &clear); assert_eq!(file.len(), length);
        assert!(!file.windows(4).any(|tag| tag == b"encv"));
    }
    #[test]
    fn invalid_offsets_fail_before_any_mutation() {
        let (mut file, _) = fixture(); let at = file.windows(4).position(|tag| tag == b"stco").unwrap() + 12;
        file[at..at + 4].copy_from_slice(&0u32.to_be_bytes()); let original = file.clone();
        assert!(decrypt_mp4(&mut file, "09090909090909090909090909090909").is_err()); assert_eq!(file, original);
    }
    #[test]
    fn extended_headers_and_keys_are_checked() {
        let mut file = words(&[1]); file.extend(b"free"); file.extend(16u64.to_be_bytes());
        assert_eq!(atoms(&file, 0..16).unwrap()[0].body, 16); file.pop();
        assert!(atoms(&file, 0..15).is_err()); assert!(decrypt_mp4(&mut [], "invalid").is_err());
    }
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn repeated_ranges_and_head_share_one_decoded_download() {
        use std::sync::{Arc, atomic::{AtomicUsize, Ordering}};
        use crate::{PluginManager, capabilities::{Codec, MediaCapabilities, MediaFormat}};
        let (file, clear) = fixture(); let length = file.len();
        let requests = Arc::new(AtomicUsize::new(0));
        let count = requests.clone();
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/video", listener.local_addr().unwrap());
        let app = axum::Router::new().route("/video", axum::routing::get(move || {
            let file = file.clone(); let count = count.clone();
            async move { count.fetch_add(1, Ordering::Relaxed); file }
        }));
        let server = tokio::spawn(async move { axum::serve(listener, app).await.unwrap(); });
        let dir = tempfile::tempdir().unwrap();
        let manager = Arc::new(PluginManager::with_mode(dir.path().into(), Some(false)).unwrap());
        manager.configure_media(MediaCapabilities { codecs: vec![Codec::H264], formats: vec![MediaFormat::Progressive] }).await.unwrap();
        let code = format!(r#"export const meta={{id:'test.cenc',name:'CENC test',version:'1.0.0',protocol:1,allowInsecureHttp:true,requires:[{{type:'feature',name:'cenc'}}]}};
            export default()=>({{media:{{getDetail(){{return {{id:'one',title:'Test',playlists:[{{id:'main',episodes:[{{id:'ep',index:1}}]}}]}};}},
            resolvePlayback(){{return {{streams:[{{url:'{url}',format:'progressive',decryption:{{scheme:'cenc',key:'09090909090909090909090909090909'}}}}]}};}}}}}});"#);
        manager.import_code(code, None, false).await.unwrap();
        let prepared = manager.prepare_media("test.cenc", serde_json::json!({"mediaId":"one","episodeId":"ep"}), 0, None, "range-check".into()).await.unwrap();
        let status = crate::media::prime_buffered(&manager, &prepared.session_id).await.unwrap();
        assert_eq!(status, 200);
        assert_eq!(requests.load(Ordering::Relaxed), 1);
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let first = client.get(&prepared.url).header("Range", "bytes=0-7").send().await.unwrap();
        assert_eq!(first.status(), 206); assert_eq!(first.bytes().await.unwrap().len(), 8);
        let second = client.get(&prepared.url).header("Range", "bytes=8-71").send().await.unwrap();
        assert_eq!(second.bytes().await.unwrap().as_ref(), clear);
        let head = client.head(&prepared.url).send().await.unwrap();
        assert_eq!(head.headers()["content-length"].to_str().unwrap().parse::<usize>().unwrap(), length);
        assert_eq!(requests.load(Ordering::Relaxed), 1);
        manager.sessions.release(&prepared.session_id); server.abort();
    }
}
