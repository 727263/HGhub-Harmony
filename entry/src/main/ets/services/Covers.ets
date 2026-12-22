import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { Plugins } from './Plugins';
import { AssetResult, ResourceRef } from '../models/Models';
export class Covers {
  private static cache: Map<string, string> = new Map();
  private static pending: Map<string, Promise<string>> = new Map();
  static clear(): void { Covers.cache.clear(); }
  static count(): number { return Covers.cache.size; }
  static async load(url: string, sourceId: string): Promise<string> {
    if (!url || !sourceId) { return ''; }
    const key = sourceId + ':' + url;
    const hit = Covers.cache.get(key);
    if (hit !== undefined) { return hit; }
    const pending = Covers.pending.get(key);
    if (pending) { return pending; }
    const task = Covers.fetch(url, sourceId, key);
    Covers.pending.set(key, task);
    try { return await task; } finally { Covers.pending.delete(key); }
  }
  private static async fetch(url: string, sourceId: string, key: string): Promise<string> {
    const asset = url.startsWith('{') ? JSON.parse(url) as ResourceRef : url;
    const result = await Plugins.request<AssetResult>('assets.prepare', { id: sourceId, assets: [asset] });
    const req = http.createHttp();
    try {
      const response = await req.request(result.urls[0], { method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 10000, readTimeout: 20000 });
      if (response.responseCode !== 200) { throw new Error('封面加载失败'); }
      const bytes = new Uint8Array(response.result as ArrayBuffer);
      if (bytes.length < 12) { throw new Error('封面为空'); }
      const mime = bytes[0] === 255 ? 'image/jpeg' : bytes[0] === 137 ? 'image/png' : bytes[0] === 71 ? 'image/gif' : 'image/webp';
      const data = 'data:' + mime + ';base64,' + new util.Base64Helper().encodeToStringSync(bytes);
      if (Covers.cache.size >= 100) { Covers.cache.clear(); }
      Covers.cache.set(key, data);
      return data;
    } finally { req.destroy(); Plugins.release(result.sessionId); }
  }
}
