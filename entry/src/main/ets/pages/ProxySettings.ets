import { router } from '@kit.ArkUI';
import { connection } from '@kit.NetworkKit';
import { ProxyConfig, Probe, PathCheck, isNode, proxyName } from '../services/ProxyConfig';

interface TestNetwork { id: number; label: string; }
function testNetwork(): TestNetwork {
  try {
    const net = connection.getDefaultNetSync();
    if (net.netId <= 0) { return { id: 0, label: '暂无网络' }; }
    const types = connection.getNetCapabilitiesSync(net).bearerTypes;
    const label = types.includes(connection.NetBearType.BEARER_VPN) ? 'VPN' :
      types.includes(connection.NetBearType.BEARER_WIFI) ? 'Wi-Fi' :
      types.includes(connection.NetBearType.BEARER_CELLULAR) ? '移动数据' : '其他网络';
    return { id: net.netId, label: label };
  } catch { return { id: -1, label: '网络类型未知' }; }
}

@Entry
@Component
struct ProxySettings {
  @State mode: string = 'off';
  @State link: string = '';
  @State message: string = '';
  @State networkLabel: string = '';
  @State pathInfo: string = '';
  @State pathHint: string = '';
  @State previous: string = '';
  private lastSummary: string = '';
  private lastNetwork: string = '';
  private lastEndpoint: string = '';
  @State google: string = '';
  @State cloudflare: string = '';
  @State googleOK: boolean = false;
  @State cloudflareOK: boolean = false;
  @State failed: boolean = false;
  @State busy: boolean = false;
  @State saving: boolean = false;
  private vless: string = '';
  private hy2: string = '';
  private draftRevision: number = 0;
  aboutToAppear(): void { this.choose(ProxyConfig.mode()); }
  onBackPress(): boolean { return this.saving; }
  private choose(mode: string): void {
    if (this.busy) { return; }
    if (this.mode === 'vless') { this.vless = this.link; }
    if (this.mode === 'hy2') { this.hy2 = this.link; }
    this.mode = mode;
    this.link = mode === 'vless' ? this.vless : mode === 'hy2' ? this.hy2 : '';
    this.resetResults();
  }
  private resetResults(): void {
    this.message = '';
    this.networkLabel = '';
    this.pathInfo = '';
    this.pathHint = '';
    this.previous = '';
    this.google = '';
    this.cloudflare = '';
    this.googleOK = false;
    this.cloudflareOK = false;
  }
  private async checkPath(): Promise<void> {
    if (this.mode === 'off') { return; }
    const path: PathCheck = await ProxyConfig.pathCheck(this.mode, this.link);
    this.pathInfo = path.protocol + '\n国内对照：' + path.direct;
    if (this.mode === 'hy2') { return; }
    this.pathInfo += '\n节点端口：' + path.tcp + ' · ' + path.ms + ' 毫秒';
    if (path.tcp !== '可达') {
      this.pathHint = path.direct === '可达' ? '国内对照可达，请检查当前网络到节点的线路。' :
        '两个地址都未连通，请检查联网权限和当前网络。';
    }
  }
  private async checkSite(isGoogle: boolean): Promise<void> {
    const target = isGoogle ? 'https://www.google.com/generate_204' : 'https://cp.cloudflare.com/generate_204';
    const result: Probe = await ProxyConfig.test(this.mode, this.link, target);
    const passed = result.ok && result.status === 204;
    const detail = passed ? '连接成功' : (result.error || '连接失败');
    const label = detail + ' · ' + result.ms + ' 毫秒';
    if (isGoogle) {
      this.googleOK = passed;
      this.google = label;
    } else {
      this.cloudflareOK = passed;
      this.cloudflare = label;
    }
  }
  private async run(save: boolean, clear: boolean = false): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    this.saving = save;
    this.failed = false;
    this.resetResults();
    this.message = save ? '正在保存…' : '';
    try {
      if (save) {
        await ProxyConfig.save(this.mode, this.link, clear);
        this.link = '';
        router.back();
      } else {
        const net = testNetwork();
        this.networkLabel = net.label + ' · ' + (this.mode === 'off' ? '直连' : proxyName(this.mode));
        const endpoint = this.mode + ':' + this.draftRevision;
        if (this.lastEndpoint === endpoint && this.lastNetwork !== net.label) {
          this.previous = this.lastSummary;
        }
        this.google = '测试中…';
        this.cloudflare = '测试中…';
        await this.checkPath();
        await Promise.all([this.checkSite(true), this.checkSite(false)]);
        const endNet = testNetwork();
        if (endNet.id !== net.id || endNet.label !== net.label) {
          this.resetResults();
          this.message = '测试期间网络发生变化，请等网络稳定后重试。';
        } else {
          if (this.googleOK || this.cloudflareOK) { this.pathHint = ''; }
          this.lastEndpoint = endpoint;
          this.lastNetwork = net.label;
          this.lastSummary = '上次 · ' + net.label + '\n' + (this.pathInfo ? this.pathInfo + '\n' : '') +
            'Google：' + this.google + '\nCloudflare：' + this.cloudflare;
        }
      }
    } catch (e) {
      this.resetResults();
      this.failed = true;
      this.message = (e as Error).message || '操作失败，请重试';
    } finally { this.busy = false; this.saving = false; }
  }
  private clearProfiles(): void {
    this.getUIContext().showAlertDialog({
      title: '清除已存代理？', message: '将关闭代理并删除已保存的 VLESS 和 Hysteria 2 节点。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '清除', action: () => { this.run(true, true); } }
    });
  }
  @Builder
  option(key: string, title: string) {
    Button(title).height(40).layoutWeight(1).fontSize(14)
      .backgroundColor(this.mode === key ? '#FFBF69' : '#2B303A')
      .fontColor(this.mode === key ? '#191C22' : '#DDE1E8')
      .enabled(!this.busy).onClick(() => { this.choose(key); }).id('proxy-' + key)
  }
  build() {
    Column() {
      Row({ space: 14 }) {
        Button('‹ 返回').height(38).fontSize(14).fontColor('#DDE1E8').backgroundColor('#20242D')
          .enabled(!this.saving).onClick(() => { router.back(); }).id('proxyBack')
        Text('网络代理').fontSize(24).fontWeight(FontWeight.Bold).fontColor('#F3F4F6').layoutWeight(1)
      }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 12 })
      Scroll() {
        Column({ space: 16 }) {
          Column({ space: 12 }) {
            Row({ space: 8 }) {
              this.option('off', '关闭')
              this.option('vless', 'VLESS')
              this.option('hy2', 'Hysteria 2')
            }.width('100%')
            Text(this.mode === 'off' ? '直接连接网络。关闭后仍会保留已存配置。' :
              '仅用于 HGhub 的内容源、封面、插件下载和视频播放。').width('100%')
              .fontColor('#A1A7B3').fontSize(13).lineHeight(20)
          }.padding(16).backgroundColor('#191C22').borderRadius(18).width('100%')
          if (isNode(this.mode)) {
            Column({ space: 12 }) {
              Text(this.mode === 'vless' ? 'TCP + REALITY' : 'Hysteria 2 · UDP')
                .width('100%').fontSize(16).fontWeight(FontWeight.Medium).fontColor('#F3F4F6')
              Text(this.mode === 'vless' ?
                '从 3X-UI 复制客户端分享链接，自动识别 Vision。' :
                '粘贴 hysteria2:// 或 hy2:// 链接。自签证书需附带 pinSHA256。')
                .width('100%').fontSize(13).fontColor('#B0B7C4').lineHeight(20)
              TextInput({ text: this.link, placeholder: ProxyConfig.hasNode(this.mode) ?
                '节点已保存，留空沿用' : this.mode === 'vless' ? '粘贴 vless:// 链接' : '粘贴 Hysteria 2 链接' })
                .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false)
                .height(48).fontSize(15).fontColor('#F3F4F6').backgroundColor('#292F39')
                .onChange((v: string) => {
                  this.link = v;
                  this.draftRevision++;
                  this.resetResults();
                }).id('proxyShare')
              Text('每种协议可保存一个节点。链接保存在本机安全存储中。')
                .width('100%').fontSize(12).fontColor('#A1A7B3').lineHeight(19)
            }.padding(16).backgroundColor('#191C22').borderRadius(18).width('100%').enabled(!this.busy)
          }
          if (this.google || this.cloudflare) {
            Column({ space: 8 }) {
              Text(this.networkLabel).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#FFBF69')
                .width('100%').id('proxyTestNetwork')
              if (this.pathInfo) {
                Text(this.pathInfo).fontSize(14).lineHeight(21).fontColor('#DDE1E8').width('100%').id('proxyPath')
              }
              Text('Google：' + this.google).fontSize(14).lineHeight(21).width('100%')
                .fontColor(this.googleOK ? '#80DEB0' : this.google === '测试中…' ? '#DDE1E8' : '#FFB4AB').id('proxyGoogle')
              Text('Cloudflare：' + this.cloudflare).fontSize(14).lineHeight(21).width('100%')
                .fontColor(this.cloudflareOK ? '#80DEB0' : this.cloudflare === '测试中…' ? '#DDE1E8' : '#FFB4AB').id('proxyCloudflare')
              if (this.pathHint && !this.busy) {
                Text(this.pathHint).fontSize(13).lineHeight(20).fontColor('#FFBF69').width('100%').id('proxyHint')
              }
            }.padding(14).backgroundColor('#191C22').borderRadius(16).width('100%')
          }
          if (this.message) {
            Text(this.message).fontSize(14).fontColor(this.failed ? '#FFB4AB' : '#FFBF69').lineHeight(21)
              .width('100%').id('proxyResult')
          }
          Row({ space: 10 }) {
            Button('测试连接').height(46).fontSize(15).fontColor('#F3F4F6').backgroundColor('#2B303A')
              .layoutWeight(1).enabled(!this.busy).onClick(() => { this.run(false); }).id('proxyTest')
            Button('保存并应用').height(46).fontSize(15).fontColor('#191C22').backgroundColor('#FFBF69')
              .layoutWeight(1).enabled(!this.busy).onClick(() => { this.run(true); }).id('proxySave')
          }.width('100%')
          Text((this.mode === 'off' ? '直连' : '通过 ' + proxyName(this.mode) + ' ') +
            '测试 Google 和 Cloudflare。' + (this.mode === 'off' ? '' : this.mode === 'hy2' ? '另直连国内地址作对照。' : '另直连国内地址及节点端口作对照。') +
            '测试不会保存设置。').fontSize(12).fontColor('#A1A7B3').lineHeight(19).width('100%')
          if (this.previous) {
            Text(this.previous).fontSize(13).lineHeight(20).fontColor('#B0B7C4').width('100%').id('proxyPrevious')
          }
          if (this.mode === 'off') {
            Button('清除已存代理').fontSize(14).fontColor('#FFB4AB').backgroundColor(Color.Transparent)
              .enabled(!this.busy).onClick(() => { this.clearProfiles(); }).id('clearProxy')
          }
        }.width('100%').constraintSize({ maxWidth: 620 }).padding({ left: 20, right: 20, bottom: 26 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor('#101114')
  }
}
