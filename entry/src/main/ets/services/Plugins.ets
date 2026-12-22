import nativeMedia from 'libentry.so';
import { Library } from './Library';
import { BridgeResult, HppParams, PluginInfo, PluginArgs, ImportPreview, ImportReport } from '../models/Models';
interface BridgeRequest { action: string; params: HppParams; }
export class Plugins {
  static proxyUnavailable: boolean = false;
  private static root: string = '';
  private static serial: number = 0;
  private static cached: PluginInfo[] = [];
  private static sourceRevision: number = 0;
  static activeRevision(): number { return Plugins.sourceRevision; }
  static init(root: string): void { Plugins.root = root; }
  static newRequestId(): string { return 'ohos-' + Date.now() + '-' + (++Plugins.serial); }
  static async request<T>(action: string, params: HppParams = {}): Promise<T> {
    if (Plugins.proxyUnavailable && !action.startsWith('proxy.') && action !== 'list' && action !== 'media.release') {
      throw new Error('无法恢复网络代理，请在设置中重新保存或关闭代理');
    }
    const request: BridgeRequest = { action: action, params: params };
    const raw = await nativeMedia.request(Plugins.root, JSON.stringify(request));
    const result = JSON.parse(raw) as BridgeResult<T>;
    if (!result.ok) { throw new Error(result.error ? result.error.message : '插件服务请求失败'); }
    return result.value;
  }
  static async list(): Promise<PluginInfo[]> { Plugins.cached = await Plugins.request<PluginInfo[]>('list'); return Plugins.cached; }
  static async info(id: string): Promise<PluginInfo> {
    const all = Plugins.cached.length ? Plugins.cached : await Plugins.list();
    const item = all.find(plugin => plugin.meta.id === id);
    if (!item) { throw new Error('内容源未安装，请到设置重新导入'); }
    if (!item.enabled) { throw new Error('此内容源已停用，请先到设置启用'); }
    if (item.error) { throw new Error(item.error.message); }
    return item;
  }
  static call<T>(id: string, method: string, args: PluginArgs): Promise<T> {
    return Plugins.request<T>('call', { id: id, method: method, args: args, requestId: Plugins.newRequestId() });
  }
  static preview(locations: string[]): Promise<ImportPreview> {
    return Plugins.request<ImportPreview>('distribution.preview', { locations: locations, requestId: Plugins.newRequestId() });
  }
  static async install(token: string, selected: string[]): Promise<ImportReport> {
    const report = await Plugins.request<ImportReport>('distribution.apply', { token: token, selected: selected, requestId: Plugins.newRequestId() });
    const current = Library.activeSource();
    if (report.items.some(item => !!item.plugin && item.id === current)) { Plugins.sourceRevision++; }
    return report;
  }
  static release(sessionId: string): void {
    if (sessionId) { Plugins.request<string>('media.release', { sessionId: sessionId }).catch(() => {}); }
  }
}
