# Harmony adapter notes
Harmony 0.3.14 ships the runtime only. Users import their own HPP plugins. App-scoped VLESS and Hysteria 2 settings are stored by the HarmonyOS Asset Store and shared by plugin, image and media requests.
Based on leizhicheng00000/hghub-multi-source, commit 0bb7c1110f717d8b20f47fd0e0b4e619173ae4f3.
The HPP runtime retains its PolyForm Noncommercial 1.0.0 license and required copyright notice; see LICENSE.
Harmony changes: QuickJS bindgen target, Harmony platform identification, media capability registration,
CENC stream metadata, an independent fixed-IV MP4 sample decoder using iso-cenc (MIT OR Apache-2.0),
and a bounded session cache that shares decoded bytes for HEAD and Range requests.
Harmony 0.3.4 adds media.prime to reuse the same session buffer before starting Video. It returns the response status only; other resource types are skipped.
No WebView login provider is registered. Plugins requiring that feature retain an explicit unavailable status.
