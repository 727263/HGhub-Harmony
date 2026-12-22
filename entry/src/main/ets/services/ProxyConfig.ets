import { connection } from '@kit.NetworkKit';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { HppParams } from '../models/Models';
import { Plugins } from './Plugins';

interface SavedProxies { mode: string; vless?: string; hy2?: string; revision?: number; }
export interface Probe { ok: boolean; ms: number; status?: number; error?: string; }
export interface PathCheck { direct: string; tcp: string; ms: number; protocol: string; }
function blank(): SavedProxies { return { mode: 'off', revision: 2 }; }

export function isNode(mode: string): boolean { return mode === 'vless' || mode === 'hy2'; }
export function proxyName(mode: string): string {
  return mode === 'hy2' ? 'Hysteria 2' : mode === 'off' ? '直连' : mode.toUpperCase();
}

function route(mode: string, link: string): HppParams {
  if (mode === 'off') { return { mode: 'off' }; }
  if (!isNode(mode)) { throw new Error('节点类型无效'); }
  if (!link) { throw new Error('请粘贴节点分享链接'); }
  if (mode === 'vless' && !link.toLowerCase().startsWith('vless://')) {
    throw new Error('请从 3X-UI 复制 vless:// 开头的客户端链接');
  }
  if (mode === 'hy2' && !/^(hy2|hysteria2):\/\//i.test(link)) {
    throw new Error('请粘贴 hysteria2:// 或 hy2:// 开头的链接');
  }
  return { mode: mode, url: link };
}

export class ProxyConfig {
  private static saved: SavedProxies = blank();
  static mode(): string { return ProxyConfig.saved.mode; }
  static label(): string {
    if (Plugins.proxyUnavailable) { return '读取失败，请重新设置'; }
    return ProxyConfig.mode() === 'off' ? '已关闭' : proxyName(ProxyConfig.mode());
  }
  private static savedLink(mode: string): string {
    if (mode === 'vless') { return ProxyConfig.saved.vless || ''; }
    if (mode === 'hy2') { return ProxyConfig.saved.hy2 || ''; }
    return '';
  }
  static hasNode(mode: string): boolean { return ProxyConfig.savedLink(mode).length > 0; }
  private static resolve(mode: string, input: string): string {
    const link = input.trim() || ProxyConfig.savedLink(mode);
    if (/[\r\n]/.test(link)) { throw new Error('每次只能粘贴一个节点'); }
    return link.split('#')[0].replace('\\://', '://');
  }
  private static query(): asset.AssetMap {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('hghub.network.proxy.v1'));
    return query;
  }
  private static async read(): Promise<SavedProxies> {
    const query = ProxyConfig.query();
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const rows = await asset.query(query);
      if (rows.length === 0) { return blank(); }
      const secret = rows[0].get(asset.Tag.SECRET) as Uint8Array;
      return JSON.parse(new util.TextDecoder('utf-8').decodeWithStream(secret)) as SavedProxies;
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) { return blank(); }
      throw new Error('无法读取安全存储');
    }
  }
  private static async write(settings: SavedProxies): Promise<void> {
    const attributes = ProxyConfig.query();
    const data = new util.TextEncoder().encodeInto(JSON.stringify(settings));
    attributes.set(asset.Tag.SECRET, data);
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    try { await asset.add(attributes); }
    catch { throw new Error('安全存储写入失败，请解锁手机并检查输入长度'); }
  }
  private static listener?: connection.NetConnection;
  private static networkId: number = -1;
  static refreshNetwork(): void {
    try {
      const next = connection.getDefaultNetSync().netId;
      if (next === ProxyConfig.networkId || next <= 0) { return; }
      ProxyConfig.networkId = next;
      if (isNode(ProxyConfig.mode())) {
        Plugins.request<boolean>('proxy.networkChanged').catch(() => {});
      }
    } catch {}
  }
  static watchNetwork(): void {
    if (ProxyConfig.listener) { return; }
    try {
      const listener = connection.createNetConnection();
      listener.on('netAvailable', () => { ProxyConfig.refreshNetwork(); });
      listener.register((err) => { if (err) { ProxyConfig.listener = undefined; } });
      ProxyConfig.listener = listener;
      ProxyConfig.refreshNetwork();
    } catch {}
  }
  static unwatchNetwork(): void {
    try { ProxyConfig.listener?.unregister(() => {}); } catch {}
    ProxyConfig.listener = undefined;
  }
  static async restore(): Promise<void> {
    try {
      const stored = await ProxyConfig.read();
      const retired = stored.mode === 'http' || stored.mode === 'socks5';
      const migrated: SavedProxies = { mode: retired ? 'off' : stored.mode, revision: 2,
        vless: stored.vless, hy2: stored.hy2 };
      ProxyConfig.saved = migrated;
      // Rewrite the existing asset atomically, retaining only supported nodes.
      if (stored.revision !== 2 || retired) { await ProxyConfig.write(migrated); }
      const mode = ProxyConfig.mode();
      await Plugins.request<boolean>('proxy.apply', route(mode, ProxyConfig.savedLink(mode)));
      Plugins.proxyUnavailable = false;
    } catch { Plugins.proxyUnavailable = true; }
  }
  static async pathCheck(mode: string, input: string): Promise<PathCheck> {
    return Plugins.request<PathCheck>('proxy.path', route(mode, ProxyConfig.resolve(mode, input)));
  }
  static async test(mode: string, input: string, target: string): Promise<Probe> {
    const params = route(mode, ProxyConfig.resolve(mode, input));
    params.target = target;
    return Plugins.request<Probe>('proxy.test', params);
  }
  static async save(mode: string, input: string, clear: boolean = false): Promise<void> {
    const link = ProxyConfig.resolve(mode, input);
    const params = route(mode, link);
    await Plugins.request<boolean>('proxy.validate', params);
    const old = ProxyConfig.saved;
    const next: SavedProxies = clear ? blank() : { mode: mode, revision: 2,
      vless: mode === 'vless' ? link : old.vless, hy2: mode === 'hy2' ? link : old.hy2 };
    await ProxyConfig.write(next);
    try { await Plugins.request<boolean>('proxy.apply', params); }
    catch (e) {
      try { await ProxyConfig.write(old); } catch { Plugins.proxyUnavailable = true; }
      throw new Error('应用代理设置失败，请重试');
    }
    ProxyConfig.saved = next;
    Plugins.proxyUnavailable = false;
  }
}
