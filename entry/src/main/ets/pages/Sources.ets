import { router } from '@kit.ArkUI';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { Plugins } from '../services/Plugins';
import { Library } from '../services/Library';
import { Api } from '../services/Api';
import { PluginInfo, ImportPreview, ImportItem, PluginSetting, Endpoint, ImportReport } from '../models/Models';

@Entry
@Component
struct Sources {
  @State sources: PluginInfo[] = [];
  @State active: string = '';
  @State address: string = '';
  @State code: string = '';
  @State mode: number = 0;
  @State busy: boolean = false;
  @State message: string = '';
  @State failed: boolean = false;
  @State previewItems: ImportItem[] = [];
  @State selected: string[] = [];
  @State previewTitle: string = '';
  @State configuring: boolean = false;
  @State configId: string = '';
  @State configName: string = '';
  @State fields: PluginSetting[] = [];
  @State values: Record<string, string | boolean | number> = {};
  @State endpoints: Endpoint[] = [];
  @State endpointId: string = '';
  @State licenseMode: boolean = false;
  @State license: string = '';
  private token: string = '';
  private cacheDir: string = '';

  aboutToAppear(): void {
    this.cacheDir = this.getUIContext().getHostContext()!.cacheDir;
    this.refresh();
  }
  private async refresh(): Promise<void> {
    try { this.sources = await Plugins.list(); this.active = Library.activeSource(); }
    catch (e) { this.status((e as Error).message, true); }
  }
  private status(message: string, failed: boolean = false): void { this.message = message; this.failed = failed; }
  private url(input: string): string {
    const raw = input.trim();
    const match = raw.match(/^https:\/\/github\.com\/([^/]+)\/([^/]+)\/blob\/([^/]+)\/(.+)$/);
    if (match) { return 'https://raw.githubusercontent.com/' + match[1] + '/' + match[2] + '/' + match[3] + '/' + match[4]; }
    if (!/^https?:\/\//i.test(raw)) { throw new Error('请输入插件文件或 manifest.json 的完整网址'); }
    return raw;
  }
  private async preview(locations: string[]): Promise<void> {
    this.busy = true; this.status('正在读取插件信息…');
    try {
      if (this.token) { await Plugins.request<string>('distribution.discard', { token: this.token }); }
      const result = await Plugins.preview(locations);
      this.token = result.token; this.previewItems = result.items; this.previewTitle = result.name || '待导入插件';
      this.selected = result.items.filter(item => !item.error).map(item => item.key);
      this.status('已读取 ' + result.items.length + ' 个插件，选择后点击导入');
    } catch (e) { this.status((e as Error).message, true); }
    finally { this.busy = false; }
  }
  private async fromUrl(): Promise<void> {
    try { await this.preview([this.url(this.address)]); }
    catch (e) { this.status((e as Error).message, true); }
  }
  private async fromFiles(): Promise<void> {
    if (this.busy) { return; }
    try {
      const view = new picker.DocumentViewPicker(this.getUIContext().getHostContext()!);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 10;
      options.fileSuffixFilters = ['JavaScript 插件|.js'];
      const uris = await view.select(options);
      if (!uris.length) { return; }
      const locations: string[] = [];
      for (let i = 0; i < uris.length; i++) {
        const file = fs.openSync(uris[i], fs.OpenMode.READ_ONLY);
        try {
          const size = fs.statSync(file.fd).size;
          if (size > 2 * 1024 * 1024) { throw new Error('插件文件不能超过 2 MiB'); }
          const buffer = new ArrayBuffer(size);
          const count = fs.readSync(file.fd, buffer);
          if (count !== size) { throw new Error('文件读取不完整，请重新选择'); }
          const target = this.cacheDir + '/import-' + Date.now() + '-' + i + '.js';
          const out = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          try { fs.writeSync(out.fd, buffer); } finally { fs.closeSync(out); }
          locations.push(target);
        } finally { fs.closeSync(file); }
      }
      await this.preview(locations);
    } catch (e) { this.status('文件导入失败：' + (e as Error).message, true); }
  }
  private async fromCode(): Promise<void> {
    if (!this.code.trim()) { this.status('请先粘贴完整的 .js 插件代码', true); return; }
    const bytes = new util.TextEncoder().encodeInto(this.code);
    if (bytes.length > 2 * 1024 * 1024) { this.status('插件文件不能超过 2 MiB', true); return; }
    const target = this.cacheDir + '/paste-' + Date.now() + '.js';
    try {
      const file = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try { fs.writeSync(file.fd, bytes.buffer); } finally { fs.closeSync(file); }
      await this.preview([target]);
    } catch (e) { this.status((e as Error).message, true); }
  }
  private async install(): Promise<void> {
    if (!this.selected.length || this.busy) { return; }
    this.busy = true; this.status('正在安装并初始化插件…');
    try {
      const report = await Plugins.install(this.token, this.selected);
      const installed = report.items.filter(item => item.plugin).length;
      const errors = report.items.filter(item => item.error).map(item => item.id + '：' + item.error!.message);
      const ready = report.items.find(item => item.plugin && item.plugin.meta.kind === 'source' && !item.plugin.error);
      if (!Library.activeSource() && ready && ready.plugin) { await Library.selectSource(ready.plugin.meta.id); }
      this.previewItems = []; this.selected = []; this.token = '';
      await this.refresh();
      this.status('已导入 ' + installed + ' 个插件' + (errors.length ? '\n' + errors.join('\n') : ''), errors.length > 0);
    } catch (e) { this.status((e as Error).message, true); }
    finally { this.busy = false; }
  }
  private async cancelPreview(): Promise<void> {
    if (this.token) { await Plugins.request<string>('distribution.discard', { token: this.token }); }
    this.token = ''; this.previewItems = []; this.selected = []; this.message = '';
  }
  private async activate(plugin: PluginInfo): Promise<void> {
    this.busy = true;
    try {
      if (!plugin.enabled || plugin.error) { await Plugins.request<PluginInfo>('enable', { id: plugin.meta.id, enabled: true }); }
      await this.refresh();
      await Plugins.info(plugin.meta.id);
      await Library.selectSource(plugin.meta.id);
      this.active = plugin.meta.id; this.status('已切换到 ' + plugin.meta.name);
    } catch (e) { this.status((e as Error).message, true); }
    finally { this.busy = false; }
  }
  private async toggle(plugin: PluginInfo): Promise<void> {
    this.busy = true;
    try {
      await Plugins.request<PluginInfo>('enable', { id: plugin.meta.id, enabled: !plugin.enabled });
      if (plugin.enabled && this.active === plugin.meta.id) { await Library.selectSource(''); }
      await this.refresh();
      this.status(plugin.enabled ? '已停用' : '已启用');
    } catch (e) { this.status((e as Error).message, true); }
    finally { this.busy = false; }
  }
  private remove(plugin: PluginInfo): void {
    this.getUIContext().showAlertDialog({ title: '移除 ' + plugin.meta.name + '？',
      message: '插件及其设置会被移除，收藏和观看记录会保留，重新导入后可继续使用。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '移除', action: () => { this.doRemove(plugin.meta.id); } } });
  }
  private async doRemove(id: string): Promise<void> {
    this.busy = true;
    try {
      await Plugins.request<string>('remove', { id: id });
      if (this.active === id) { await Library.selectSource(''); }
      await this.refresh(); this.status('插件已移除');
    } catch (e) { this.status((e as Error).message, true); }
    finally { this.busy = false; }
  }
  private async test(plugin: PluginInfo): Promise<void> {
    this.busy = true; this.status('正在检查 ' + plugin.meta.name + '…');
    try {
      await Plugins.request<PluginInfo>('retry', { id: plugin.meta.id });
      await this.refresh();
      const data = await Api.feed(plugin.meta.id, '');
      this.status(plugin.meta.name + ' 连接正常，获取 ' + data.items.length + ' 项内容');
    } catch (e) { this.status(plugin.meta.name + '：' + (e as Error).message, true); }
    finally { this.busy = false; }
  }
  private async configure(plugin: PluginInfo): Promise<void> {
    this.configId = plugin.meta.id; this.configName = plugin.meta.name; this.fields = plugin.meta.settings || [];
    this.endpoints = []; this.endpointId = plugin.endpoint ? plugin.endpoint.id : '';
    try {
      this.values = await Plugins.request<Record<string, string | boolean | number>>('settings.get', { id: plugin.meta.id });
      if (plugin.methods.includes('endpoints.list')) {
        this.endpoints = await Plugins.request<Endpoint[]>('endpoint.list', { id: plugin.meta.id, requestId: Plugins.newRequestId() });
      }
      this.licenseMode = false; this.configuring = true;
    } catch (e) { this.status((e as Error).message, true); }
  }
  private fieldValue(field: PluginSetting): string | boolean | number {
    const value = this.values[field.key];
    return value === undefined ? field.default === undefined ? '' : field.default : value;
  }
  private async saveField(field: PluginSetting, value: string | boolean | number): Promise<void> {
    try {
      await Plugins.request<PluginInfo>('settings.set', { id: this.configId, key: field.key, value: value });
      this.values[field.key] = value; await this.refresh();
    } catch (e) { this.status((e as Error).message, true); this.configuring = false; }
  }
  private async setEndpoint(id: string): Promise<void> {
    try { await Plugins.request<PluginInfo>('endpoint.set', { id: this.configId, endpointId: id }); this.endpointId = id; await this.refresh(); }
    catch (e) { this.status((e as Error).message, true); this.configuring = false; }
  }
  private async readLicense(): Promise<void> {
    try {
      const resources = this.getUIContext().getHostContext()!.resourceManager;
      const hpp = await resources.getRawFileContent('HPP-LICENSE.txt');
      const thirdParty = await resources.getRawFileContent('THIRD-PARTY-LICENSES.txt');
      this.license = new util.TextDecoder('utf-8').decodeWithStream(hpp) + '\n\n' +
        new util.TextDecoder('utf-8').decodeWithStream(thirdParty);
      this.licenseMode = true; this.configuring = true;
    } catch (e) { this.status((e as Error).message, true); }
  }
  @Builder
  sheetPanel() {
    if (this.licenseMode) { this.licensePanel(); }
    else { this.configPanel(); }
  }
  @Builder
  configPanel() {
    Scroll() {
      Column({ space: 18 }) {
        if (this.endpoints.length) {
          Text('访问线路').fontSize(16).fontColor('#F3F4F6').width('100%')
          ForEach(this.endpoints, (endpoint: Endpoint) => {
            Button((this.endpointId === endpoint.id ? '✓  ' : '') + (endpoint.label || endpoint.id))
              .width('100%').fontColor('#F3F4F6').backgroundColor(this.endpointId === endpoint.id ? '#685139' : '#2B303A')
              .onClick(() => { this.setEndpoint(endpoint.id); })
          }, (endpoint: Endpoint) => endpoint.id)
        }
        ForEach(this.fields, (field: PluginSetting) => {
          Column({ space: 10 }) {
            Text(field.label).fontSize(16).fontColor('#F3F4F6').width('100%')
            if (field.description) { Text(field.description).fontSize(12).fontColor('#A1A7B3').lineHeight(20).width('100%') }
            if (field.type === 'switch') {
              Toggle({ type: ToggleType.Switch, isOn: this.fieldValue(field) === true }).selectedColor('#FFBF69')
                .onChange((value: boolean) => { this.saveField(field, value); })
            } else if (field.type === 'select') {
              Select((field.options || []).map((option): SelectOption => ({ value: option.label })))
                .value((field.options || []).find(option => option.value === this.fieldValue(field))?.label || '选择')
                .fontColor('#F3F4F6').backgroundColor('#2B303A')
                .onSelect((index: number) => { if (field.options) { this.saveField(field, field.options[index].value); } })
            } else {
              TextInput({ text: String(this.fieldValue(field)), placeholder: field.placeholder || '输入后按完成保存' })
                .type(field.type === 'password' ? InputType.Password : field.type === 'number' ? InputType.Number : InputType.Normal)
                .fontColor('#F3F4F6').backgroundColor('#2B303A').height(46)
                .onChange((value: string) => { this.values[field.key] = value; })
                .onSubmit(() => { this.saveField(field, field.type === 'number' ? Number(this.values[field.key]) : String(this.values[field.key])); })
              Button('保存此项').fontColor('#FFBF69').backgroundColor('#2B303A').height(36)
                .onClick(() => { this.saveField(field, field.type === 'number' ? Number(this.values[field.key]) : String(this.values[field.key])); })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (field: PluginSetting) => field.key)
        if (!this.fields.length && !this.endpoints.length) { Text('这个插件没有可调整的设置').fontColor('#A1A7B3') }
        Button('完成').width('100%').backgroundColor('#FFBF69').fontColor('#191C22').onClick(() => { this.configuring = false; })
      }.padding(22).width('100%')
    }.width('100%').height('100%')
  }
  @Builder
  licensePanel() {
    Scroll() { Text(this.license).fontColor('#DDE1E8').fontSize(12).lineHeight(20).padding(22) }.width('100%').height('100%')
  }
  build() {
    Column({ space: 12 }) {
      Row({ space: 14 }) {
        Button('‹ 返回').height(38).fontSize(14).fontColor('#DDE1E8').backgroundColor('#20242D').onClick(() => { router.back(); })
        Text('内容源与插件').fontSize(24).fontWeight(FontWeight.Bold).fontColor('#F3F4F6').layoutWeight(1)
      }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 4 })
      Scroll() {
        Column({ space: 18 }) {
          Column({ space: 14 }) {
            Text('添加你自己的内容源').fontSize(18).fontWeight(FontWeight.Medium).fontColor('#F3F4F6').width('100%')
            Text('支持 HGhub HPP 协议 1 的单文件 .js 插件，以及网址中的 manifest.json 插件列表。').fontSize(13).fontColor('#A1A7B3').lineHeight(20).width('100%')
            Row({ space: 8 }) {
              ForEach([0, 1, 2], (value: number) => {
                Button(value === 0 ? '插件网址' : value === 1 ? '本地文件' : '粘贴代码').height(36).fontSize(12).layoutWeight(1)
                  .backgroundColor(this.mode === value ? '#FFBF69' : '#2B303A').fontColor(this.mode === value ? '#191C22' : '#DDE1E8')
                  .onClick(() => { this.mode = value; })
              })
            }.width('100%')
            if (this.mode === 0) {
              TextInput({ text: this.address, placeholder: 'https://…/source.js 或 manifest.json' })
                .height(48).fontColor('#F3F4F6').placeholderColor('#929BAC').backgroundColor('#252A34')
                .onChange((value: string) => { this.address = value; }).id('sourceUrl')
              Button('读取插件列表').width('100%').height(42).backgroundColor('#FFBF69').fontColor('#191C22')
                .enabled(!this.busy && !!this.address.trim()).onClick(() => { this.fromUrl(); }).id('previewUrl')
            } else if (this.mode === 1) {
              Button('选择 .js 文件').width('100%').height(44).backgroundColor('#FFBF69').fontColor('#191C22')
                .enabled(!this.busy).onClick(() => { this.fromFiles(); }).id('pickPlugin')
            } else {
              TextArea({ text: this.code, placeholder: '粘贴完整的 HGhub 插件代码' }).height(150).fontSize(12)
                .fontColor('#F3F4F6').placeholderColor('#929BAC').backgroundColor('#252A34').onChange((value: string) => { this.code = value; })
              Button('读取插件信息').width('100%').height(42).backgroundColor('#FFBF69').fontColor('#191C22')
                .enabled(!this.busy).onClick(() => { this.fromCode(); })
            }
          }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
          if (this.busy) { LoadingProgress().width(28).height(28).color('#FFBF69') }
          if (this.message) { Text(this.message).fontSize(13).fontColor(this.failed ? '#FFB4AB' : '#FFBF69').lineHeight(21).width('100%').id('sourceMessage') }
          if (this.previewItems.length) {
            Column({ space: 12 }) {
              Text(this.previewTitle).fontSize(17).fontColor('#F3F4F6').width('100%')
              Row({ space: 12 }) {
                Button('全选').height(32).fontSize(12).backgroundColor('#2B303A').fontColor('#DDE1E8')
                  .onClick(() => { this.selected = this.previewItems.filter(item => !item.error).map(item => item.key); })
                Button('全不选').height(32).fontSize(12).backgroundColor('#2B303A').fontColor('#DDE1E8').onClick(() => { this.selected = []; })
                Text('已选 ' + this.selected.length).fontSize(12).fontColor('#A1A7B3')
              }.width('100%')
              ForEach(this.previewItems, (item: ImportItem) => {
                Row({ space: 12 }) {
                  Checkbox({ name: item.key }).select(this.selected.includes(item.key)).selectedColor('#FFBF69').enabled(!item.error && !this.busy)
                    .onChange((checked: boolean) => { this.selected = checked ? [...this.selected.filter(key => key !== item.key), item.key] : this.selected.filter(key => key !== item.key); })
                  Column({ space: 4 }) {
                    Text(item.name + '  ' + item.version).fontSize(15).fontColor('#F3F4F6')
                    Text(item.error ? item.error.message : item.installedVersion ? '已安装 ' + item.installedVersion : item.id).fontSize(12).fontColor(item.error ? '#FFB4AB' : '#929BAC')
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                }.width('100%')
              }, (item: ImportItem) => item.key)
            }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
          }
          Text('已安装 · ' + this.sources.length).fontSize(16).fontColor('#F3F4F6').width('100%')
          if (!this.sources.length) { Text('还没有安装内容源。添加后即可浏览、搜索和播放。').fontSize(14).fontColor('#A1A7B3').lineHeight(22).padding(18) }
          ForEach(this.sources, (plugin: PluginInfo) => {
            Column({ space: 12 }) {
              Row() {
                Text(plugin.meta.name).fontSize(18).fontWeight(FontWeight.Medium).fontColor('#F3F4F6').layoutWeight(1)
                Text(this.active === plugin.meta.id ? '当前内容源' : plugin.enabled ? '已启用' : '已停用').fontSize(12).fontColor(this.active === plugin.meta.id ? '#FFBF69' : '#929BAC')
              }.width('100%')
              Text(plugin.meta.id + ' · ' + plugin.meta.version + (plugin.meta.kind === 'resolver' ? ' · 解析器' : '')).fontSize(12).fontColor('#929BAC').width('100%')
              if (plugin.error) { Text(plugin.error.message).fontSize(13).fontColor('#FFB4AB').lineHeight(20).width('100%') }
              Row({ space: 8 }) {
                if (plugin.meta.kind !== 'resolver') {
                  Button(this.active === plugin.meta.id ? '使用中' : '使用此源').height(36).fontSize(12).layoutWeight(1).backgroundColor('#FFBF69').fontColor('#191C22')
                    .enabled(!this.busy).onClick(() => { this.activate(plugin); }).id('activate-' + plugin.meta.id)
                }
                Button('插件设置').height(36).fontSize(12).layoutWeight(1).backgroundColor('#2B303A').fontColor('#DDE1E8')
                  .enabled(!this.busy).onClick(() => { this.configure(plugin); }).id('configure-' + plugin.meta.id)
                Button(plugin.enabled ? '停用' : '启用').height(36).fontSize(12).layoutWeight(1).backgroundColor('#2B303A').fontColor('#DDE1E8')
                  .enabled(!this.busy).onClick(() => { this.toggle(plugin); })
              }.width('100%')
              Row({ space: 14 }) {
                Text('检查连接').fontSize(12).fontColor('#FFBF69').onClick(() => { if (!this.busy) { this.test(plugin); } })
                if (plugin.meta.updateUrl || (plugin.source && /^https?:/.test(plugin.source))) {
                  Text('读取更新').fontSize(12).fontColor('#FFBF69').onClick(() => { if (!this.busy) { this.preview([plugin.meta.updateUrl || plugin.source!]); } })
                }
                Blank()
                Text('移除').fontSize(12).fontColor('#FFB4AB').onClick(() => { if (!this.busy) { this.remove(plugin); } })
              }.width('100%')
            }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
          }, (plugin: PluginInfo) => plugin.meta.id + ':' + plugin.meta.version + ':' +
            String(plugin.enabled) + ':' + plugin.status + ':' + (plugin.error?.message || ''))
          Text('插件运行库与第三方许可').fontSize(12).fontColor('#818998').padding({ top: 4, bottom: 20 }).onClick(() => { this.readLicense(); })
        }.width('100%').constraintSize({ maxWidth: 680 }).padding({ left: 20, right: 20, bottom: 20 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      if (this.previewItems.length) {
        Row({ space: 12 }) {
          Button('取消').height(44).fontColor('#DDE1E8').backgroundColor('#2B303A')
            .enabled(!this.busy).onClick(() => { this.cancelPreview(); })
          Button('导入所选（' + this.selected.length + '）').height(44).layoutWeight(1).backgroundColor('#FFBF69').fontColor('#191C22')
            .enabled(!this.busy && this.selected.length > 0).onClick(() => { this.install(); }).id('installPlugins')
        }.padding({ left: 20, right: 20, top: 12, bottom: 16 }).width('100%').backgroundColor('#16191F')
      }
    }.width('100%').height('100%').backgroundColor('#101114')
      .bindSheet($$this.configuring, this.sheetPanel(), { height: SheetSize.LARGE,
        title: { title: this.licenseMode ? '第三方许可' : this.configName, subtitle: this.licenseMode ? '' : '插件设置保存在本机' }, backgroundColor: '#191C22' })
  }
}
