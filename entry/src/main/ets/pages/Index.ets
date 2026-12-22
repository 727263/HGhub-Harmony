import { router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Api } from '../services/Api';
import { Plugins } from '../services/Plugins';
import { ProxyConfig } from '../services/ProxyConfig';
import { Library } from '../services/Library';
import { Covers } from '../services/Covers';
import { Card, PlayerRoute, Progress, Settings, Category, PluginInfo } from '../models/Models';
import { Poster } from '../components/Poster';
import { cardDuration, cardSubtitle } from '../services/CardText';

@Entry
@Component
struct Index {
  @State items: Card[] = [];
  @State history: Progress[] = [];
  @State query: string = '';
  @State keyword: string = '';
  @State tab: number = 0;
  @State loading: boolean = false;
  @State refreshing: boolean = false;
  @State refreshFailed: boolean = false;
  @State error: string = '';
  @State activeSource: string = '';
  @State sourceName: string = '';
  @State categories: Category[] = [];
  @State category: string = '';
  private cursor: string | undefined = undefined;
  private exhausted: boolean = false;
  @State viewport: number = 480;
  @State prefs: Settings = { autoPlay: true, autoNext: true, rememberPosition: true, gridColumns: 0 };
  @State checking: boolean = false;
  @State networkStatus: string = '';
  @State proxyLabel: string = ProxyConfig.label();
  @State cacheCount: number = 0;
  @State notice: string = '';
  private requestId: number = 0;
  private bootingSources: boolean = false;
  private loadedRevision: number = 0;
  private labels: string[] = ['发现', '收藏', '足迹', '设置'];
  private icons: Resource[] = [$r('app.media.nav_discover'), $r('app.media.nav_favorite'), $r('app.media.nav_history'), $r('app.media.nav_settings')];
  private selectedIcons: Resource[] = [$r('app.media.nav_discover_active'), $r('app.media.nav_favorite_active'), $r('app.media.nav_history_active'), $r('app.media.nav_settings_active')];

  aboutToAppear(): void { this.prefs = Library.settings(); this.bootSources(); }
  private async bootSources(): Promise<void> {
    // aboutToAppear and onPageShow may run while the plugin list is loading.
    if (this.bootingSources) { return; }
    this.bootingSources = true;
    this.loading = true;
    try {
      const all = await Plugins.list();
      const id = Library.activeSource();
      this.loadedRevision = Plugins.activeRevision();
      const selected = all.find(item => item.meta.id === id);
      this.activeSource = selected ? selected.meta.id : '';
      this.sourceName = selected ? selected.meta.name : '';
      this.categories = [];
      this.category = '';
      this.reload();
      if (this.activeSource) {
        const source = this.activeSource;
        Api.categories(source).then(items => { if (this.activeSource === source) { this.categories = items; } }).catch(() => {});
      }
    } catch (e) { this.error = (e as Error).message; this.loading = false; }
    finally { this.bootingSources = false; }
  }
  onPageShow(): void {
    this.proxyLabel = ProxyConfig.label();
    this.networkStatus = '';
    this.prefs = Library.settings();
    this.history = Library.history();
    this.cacheCount = Covers.count();
    if (this.activeSource !== Library.activeSource() || this.loadedRevision !== Plugins.activeRevision()) {
      this.bootSources();
    }
    else if (this.tab === 1) { this.items = Library.favorites(); }
  }
  private selectTab(value: number): void {
    if (this.tab === value) { return; }
    this.tab = value;
    this.notice = '';
    this.reload();
  }
  private reload(): void {
    this.requestId++;
    this.loading = false;
    this.refreshing = false;
    this.refreshFailed = false;
    this.items = [];
    this.cursor = undefined;
    this.exhausted = false;
    this.error = '';
    this.history = Library.history();
    this.cacheCount = Covers.count();
    if (this.tab === 1) { this.items = Library.favorites(); return; }
    if (this.tab === 0) { this.load(); }
  }
  private async load(refresh: boolean = false): Promise<void> {
    if (this.tab !== 0 || !this.activeSource) {
      if (refresh) { this.refreshing = false; }
      return;
    }
    if (!refresh && (this.loading || this.exhausted)) { return; }
    // A refresh supersedes pending pagination, but keeps its list and cursor until success.
    if (refresh) { this.requestId++; this.refreshing = true; }
    const stamp = this.requestId;
    const cursor = refresh ? undefined : this.cursor;
    this.loading = true;
    this.error = '';
    this.refreshFailed = false;
    try {
      const data = await Api.feed(this.activeSource, this.keyword, cursor, this.category);
      if (stamp !== this.requestId) { return; }
      const nextItems: Card[] = refresh ? [] : this.items.slice();
      const seen = new Set<string>(nextItems.map((card: Card) => card.id));
      data.items.forEach((card: Card) => {
        if (!seen.has(card.id)) { seen.add(card.id); nextItems.push(card); }
      });
      this.exhausted = !data.next || data.next === cursor;
      this.cursor = data.next || undefined;
      this.items = nextItems;
      hilog.info(0x0000, 'HGFeed', '%{public}s items=%{public}d more=%{public}s',
        refresh ? 'refresh' : cursor ? 'append' : 'initial', nextItems.length, String(!this.exhausted));
    } catch (e) {
      if (stamp === this.requestId) {
        this.refreshFailed = refresh;
        this.error = (e as Error).message || '暂时无法加载内容';
      }
    } finally {
      if (stamp === this.requestId) { this.loading = false; this.refreshing = false; }
    }
  }
  private open(videoId: string, sourceId: string): void {
    const params: PlayerRoute = { id: videoId, sourceId: sourceId };
    router.pushUrl({ url: 'pages/Player', params: params });
  }
  private columns(): string {
    if (this.prefs.gridColumns === 2) { return '1fr 1fr'; }
    if (this.prefs.gridColumns === 3) { return '1fr 1fr 1fr'; }
    return this.viewport >= 840 ? '1fr 1fr 1fr 1fr 1fr' : this.viewport >= 600 ? '1fr 1fr 1fr 1fr' : this.viewport >= 480 ? '1fr 1fr 1fr' : '1fr 1fr';
  }
  private async savePrefs(): Promise<void> {
    try { await Library.updateSettings(this.prefs); }
    catch (_) { this.notice = '设置保存失败，请重试'; }
  }
  private async diagnose(): Promise<void> {
    if (this.checking) { return; }
    if (!this.activeSource) { this.networkStatus = '请先添加并选择一个内容源'; return; }
    this.checking = true;
    this.networkStatus = '正在检查内容服务…';
    try {
      await Api.feed(this.activeSource, '');
      this.networkStatus = '内容服务连接正常';
    } catch (e) { this.networkStatus = '连接失败 · ' + (e as Error).message; }
    finally { this.checking = false; }
  }
  private confirmClearHistory(): void {
    this.getUIContext().showAlertDialog({
      title: '清空观看记录？', message: '将删除本机的播放进度，收藏会保留。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '清空', action: () => {
        Library.clearHistory().then(() => { this.history = []; this.notice = '观看记录已清空'; })
          .catch(() => { this.notice = '清空失败，请重试'; });
      } }
    });
  }

  @Builder
  emptyState(title: string, description: string) {
    Column({ space: 12 }) {
      Text(this.tab === 1 ? '♡' : '◷').fontSize(40).fontColor('#FFBF69')
      Text(title).fontSize(19).fontWeight(FontWeight.Medium).fontColor('#F3F4F6')
      Text(description).fontSize(14).fontColor('#A1A7B3').textAlign(TextAlign.Center).lineHeight(22)
    }.width('100%').padding(32).backgroundColor('#191C22').borderRadius(18)
  }

  @Builder
  contentGrid() {
    Column({ space: 16 }) {
      if (this.tab === 0) {
        Search({ placeholder: '在当前内容源搜索', value: this.query })
          .height(48).fontColor('#F3F4F6').placeholderColor('#9DA4B2')
          .searchIcon({ color: '#A1A7B3', size: 18 }).backgroundColor('#20242D')
          .searchButton('搜索').onChange((value: string) => { this.query = value; })
          .onSubmit(() => { this.keyword = this.query.trim(); this.reload(); })
          .id('searchField')
        Row() {
          Text(this.keyword.length > 0 ? '“' + this.keyword + '”的搜索结果' : '为你发现').fontSize(17).fontWeight(FontWeight.Medium).fontColor('#F3F4F6')
          Blank()
          if (this.keyword.length > 0) {
            Text('清除搜索').fontSize(13).fontColor('#FFBF69').onClick(() => { this.query = ''; this.keyword = ''; this.reload(); })
          } else {
            Text(this.sourceName || '选择内容源').fontSize(12).fontColor('#8E96A5')
          }
        }.width('100%')
      }
      if (this.tab === 0) {
        Row({ space: 10 }) {
          Button((this.sourceName || '添加内容源') + '  ⌄').height(36).fontSize(13).fontColor('#FFBF69').backgroundColor('#2B303A')
            .onClick(() => { router.pushUrl({ url: 'pages/Sources' }); }).id('sourcePicker')
          Scroll() {
            Row({ space: 8 }) {
              Button('推荐').height(34).fontSize(12).backgroundColor(this.category === '' ? '#685139' : '#20242D').fontColor('#F3F4F6')
                .onClick(() => { this.category = ''; this.keyword = ''; this.query = ''; this.reload(); })
              ForEach(this.categories, (item: Category) => {
                Button(item.label).height(34).fontSize(12).backgroundColor(this.category === item.id ? '#685139' : '#20242D').fontColor('#F3F4F6')
                  .onClick(() => { this.category = item.id; this.keyword = ''; this.query = ''; this.reload(); })
              }, (item: Category) => item.id)
            }
          }.layoutWeight(1).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        }.width('100%')
      }
      if (this.tab === 0 && !this.activeSource && !this.loading) {
        Column({ space: 14 }) {
          Text('添加你自己的内容源').fontSize(20).fontWeight(FontWeight.Medium).fontColor('#F3F4F6')
          Text('导入 HGhub 的 .js 插件，就能在这里浏览、搜索和播放。').fontSize(14).fontColor('#A1A7B3').textAlign(TextAlign.Center).lineHeight(22)
          Button('添加内容源').height(44).backgroundColor('#FFBF69').fontColor('#191C22')
            .onClick(() => { router.pushUrl({ url: 'pages/Sources' }); }).id('addFirstSource')
        }.width('100%').padding(28).backgroundColor('#191C22').borderRadius(18)
      }
      if (this.error.length > 0 && this.items.length === 0) {
        Column({ space: 14 }) {
          Text('暂时连接不上内容源').fontSize(19).fontWeight(FontWeight.Medium).fontColor('#F3F4F6')
          Text('可以重试，或到内容源管理中切换线路和插件。').fontSize(14).fontColor('#A1A7B3').lineHeight(22).textAlign(TextAlign.Center)
          Text(this.error).fontSize(12).fontColor('#FFB4AB').maxLines(3)
          Row({ space: 12 }) {
            Button('重新加载').fontColor('#191C22').backgroundColor('#FFBF69').height(42).onClick(() => { this.load(this.refreshFailed); }).id('retryFeed')
            Button('管理内容源').fontColor('#DDE1E8').backgroundColor('#2B303A').height(42).onClick(() => { router.pushUrl({ url: 'pages/Sources' }); })
          }
        }.padding(24).width('100%').backgroundColor('#191C22').borderRadius(18).margin({ top: 12 })
      }
      if (this.loading && !this.refreshing && this.items.length === 0) {
        Column({ space: 12 }) {
          LoadingProgress().width(36).height(36).color('#FFBF69')
          Text('正在加载故事…').fontSize(14).fontColor('#A1A7B3')
        }.width('100%').padding(36)
      }
      if (!this.loading && this.items.length === 0 && this.error.length === 0 && (this.tab === 1 || !!this.activeSource)) {
        this.emptyState(this.tab === 1 ? '还没有收藏' : '没有找到相关短剧', this.tab === 1 ? '在播放页收藏喜欢的故事，就能在这里找到。' : '换个关键词再试试。')
      }
      Refresh({ refreshing: $$this.refreshing }) {
        Grid() {
          ForEach(this.items, (card: Card) => {
            GridItem() {
              Column({ space: 8 }) {
                Stack({ alignContent: Alignment.BottomEnd }) {
                  Poster({ url: card.cover, sourceId: card.sourceId })
                  if (cardDuration(card)) {
                    Text(cardDuration(card)).fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
                      .maxLines(1).padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor('#B8000000').borderRadius(5).margin(6)
                  }
                }.width('100%')
                Text(card.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#F3F4F6').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                Text(cardSubtitle(card)).fontSize(12).fontColor('#A1AABB').maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              }.onClick(() => { this.open(card.id, card.sourceId); })
            }
          }, (card: Card) => this.requestId + ':' + card.sourceId + ':' + card.id)
        }.columnsTemplate(this.columns()).columnsGap(12).rowsGap(20).width('100%').height('100%')
          .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
          .onReachEnd(() => { if (!this.error || this.refreshFailed) { this.load(); } }).id('contentGrid')
      }.width('100%').layoutWeight(1).refreshOffset(56)
        .pullToRefresh(this.tab === 0 && !!this.activeSource)
        .onRefreshing(() => { this.load(true); }).id('feedRefresh')
      if (this.loading && !this.refreshing && this.items.length > 0) {
        LoadingProgress().width(26).height(26).color('#FFBF69')
      }
      if (this.error.length > 0 && this.items.length > 0) {
        Button(this.refreshFailed ? '刷新失败，点击重试' : '加载更多失败，点击重试')
          .fontColor('#FFBF69').backgroundColor('#20242D').onClick(() => { this.load(this.refreshFailed); })
      }
    }.width('100%').height('100%')
  }

  @Builder
  historyPage() {
    if (this.history.length === 0) {
      Column() { this.emptyState('还没有观看记录', '播放后会记住看到哪一集、哪一秒。') }.padding({ top: 12 }).width('100%')
    } else {
      List({ space: 12 }) {
        ForEach(this.history, (item: Progress) => {
          ListItem() {
            Row({ space: 14 }) {
              Column() { Poster({ url: item.cover, sourceId: item.sourceId }) }.width(76)
              Column({ space: 9 }) {
                Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor('#F3F4F6').maxLines(2)
                Text('第 ' + item.episode + ' 集 · 已看 ' + Math.floor(item.seconds / 60) + ' 分 ' + Math.floor(item.seconds % 60) + ' 秒').fontSize(12).fontColor('#A1A7B3')
                Text('继续观看  →').fontSize(13).fontColor('#FFBF69')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            }.padding(14).width('100%').backgroundColor('#191C22').borderRadius(16).onClick(() => { this.open(item.id, item.sourceId); })
          }
        }, (item: Progress) => item.sourceId + ':' + item.id)
      }.width('100%').height('100%').id('historyList')
    }
  }

  @Builder
  toggleRow(title: string, description: string, enabled: boolean, kind: number) {
    Row({ space: 16 }) {
      Column({ space: 5 }) {
        Text(title).fontSize(16).fontColor('#F3F4F6')
        Text(description).fontSize(12).fontColor('#929BAC').lineHeight(18)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: enabled }).selectedColor('#FFBF69')
        .onChange((value: boolean) => {
          this.prefs = {
            autoPlay: kind === 0 ? value : this.prefs.autoPlay,
            autoNext: kind === 1 ? value : this.prefs.autoNext,
            rememberPosition: kind === 2 ? value : this.prefs.rememberPosition,
            gridColumns: this.prefs.gridColumns
          };
          this.savePrefs();
        })
    }.padding({ top: 16, bottom: 16 }).width('100%')
  }

  @Builder
  settingsPage() {
    Scroll() {
      Column({ space: 20 }) {
        Column({ space: 12 }) {
          Text('内容源与插件').fontSize(13).fontColor('#FFBF69').width('100%')
          Text(this.sourceName || '添加你自己的内容源').fontSize(18).fontColor('#F3F4F6').width('100%')
          Text('支持本地 .js、插件网址和 manifest.json 插件列表。').fontSize(13).fontColor('#929BAC').width('100%').lineHeight(20)
          Button('添加与管理插件').height(42).width('100%').fontColor('#191C22').backgroundColor('#FFBF69')
            .onClick(() => { router.pushUrl({ url: 'pages/Sources' }); }).id('manageSourcesTop')
        }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
        Column() {
          Text('播放偏好').fontSize(13).fontColor('#FFBF69').width('100%').margin({ bottom: 2 })
          this.toggleRow('进入后自动播放', '打开播放页后开始播放', this.prefs.autoPlay, 0)
          Divider().color('#2B303A')
          this.toggleRow('自动播放下一集', '当前集结束后继续播放', this.prefs.autoNext, 1)
          Divider().color('#2B303A')
          this.toggleRow('断点续播', '重新打开时回到上次播放位置', this.prefs.rememberPosition, 2)
        }.padding({ left: 18, right: 18, top: 18, bottom: 2 }).width('100%').backgroundColor('#191C22').borderRadius(18)
        Column({ space: 14 }) {
          Text('显示与布局').fontSize(13).fontColor('#FFBF69').width('100%')
          Text('封面排列').fontSize(16).fontColor('#F3F4F6').width('100%')
          Row({ space: 8 }) {
            ForEach([0, 2, 3], (mode: number) => {
              Button(mode === 0 ? '自动适配' : mode === 2 ? '宽松 · 两列' : '紧凑 · 三列')
                .fontSize(12).height(38).layoutWeight(1)
                .backgroundColor(this.prefs.gridColumns === mode ? '#FFBF69' : '#2B303A')
                .fontColor(this.prefs.gridColumns === mode ? '#191C22' : '#DDE1E8')
                .onClick(() => {
                  this.prefs = { autoPlay: this.prefs.autoPlay, autoNext: this.prefs.autoNext, rememberPosition: this.prefs.rememberPosition, gridColumns: mode };
                  this.savePrefs();
                })
            })
          }.width('100%')
          Text('自动模式随窗口宽度调整列数，封面保持比例。').fontSize(12).fontColor('#929BAC').width('100%')
        }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
        Column({ space: 14 }) {
          Text('网络与内容').fontSize(13).fontColor('#FFBF69').width('100%')
          Row({ space: 8 }) {
            Text('网络代理').fontSize(16).fontColor('#F3F4F6').layoutWeight(1)
            Text(this.proxyLabel).fontSize(13).fontColor('#FFBF69')
            Text('›').fontSize(22).fontColor('#A1A7B3')
          }.height(46).width('100%').id('networkProxy')
            .onClick(() => { router.pushUrl({ url: 'pages/ProxySettings' }); })
          Divider().color('#2B303A')
          Text(this.sourceName || '尚未选择内容源').fontSize(16).fontColor('#F3F4F6').width('100%')
          if (this.networkStatus.length > 0) { Text(this.networkStatus).fontSize(13).fontColor('#DDE1E8').width('100%').lineHeight(20) }
          Button(this.checking ? '正在检查…' : '检查连接').height(40).fontSize(14).backgroundColor('#2B303A').fontColor('#FFBF69')
            .enabled(!this.checking).onClick(() => { this.diagnose(); }).id('networkCheck')
        }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
        Column({ space: 14 }) {
          Text('本地数据').fontSize(13).fontColor('#FFBF69').width('100%')
          Row() {
            Column({ space: 5 }) {
              Text('封面缓存').fontSize(16).fontColor('#F3F4F6')
              Text('内存中 ' + this.cacheCount + ' 张封面').fontSize(12).fontColor('#929BAC')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Button('清理').height(36).fontSize(13).backgroundColor('#2B303A').fontColor('#DDE1E8')
              .onClick(() => { Covers.clear(); this.cacheCount = Covers.count(); this.notice = '封面缓存已清理'; })
          }.width('100%')
          Divider().color('#2B303A')
          Row() {
            Column({ space: 5 }) {
              Text('观看记录').fontSize(16).fontColor('#F3F4F6')
              Text('已保存 ' + this.history.length + ' 部短剧的进度').fontSize(12).fontColor('#929BAC')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Button('清空').height(36).fontSize(13).backgroundColor('#2B303A').fontColor('#FFB4AB')
              .onClick(() => { this.confirmClearHistory(); })
          }.width('100%')
        }.padding(18).width('100%').backgroundColor('#191C22').borderRadius(18)
        if (this.notice.length > 0) { Text(this.notice).fontSize(13).fontColor('#FFBF69') }
        Text('HGhub  0.3.14\n鸿蒙原生版').fontSize(12).fontColor('#818998').textAlign(TextAlign.Center).lineHeight(22).padding({ top: 4, bottom: 16 })
      }.width('100%').constraintSize({ maxWidth: 680 }).padding({ top: 4, bottom: 16 })
    }.width('100%').height('100%').scrollBar(BarState.Off).id('settingsPage')
  }

  build() {
    Column() {
      Column({ space: 3 }) {
        Text(this.tab === 0 ? 'HGhub' : this.tab === 1 ? '我的收藏' : this.tab === 2 ? '观看足迹' : '设置')
          .fontSize(this.tab === 0 ? 28 : 25).fontWeight(FontWeight.Bold).fontColor(this.tab === 0 ? '#FFBF69' : '#F3F4F6')
        Text(this.tab === 0 ? '好故事，随时开场' : this.tab === 1 ? '喜欢的故事，留在这里' : this.tab === 2 ? '接着上次，继续看' : '按你的习惯调整').fontSize(12).fontColor('#929BAC')
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 20, right: 20, top: 14, bottom: 20 })
      Column() {
        if (this.tab <= 1) { this.contentGrid(); }
        else if (this.tab === 2) { this.historyPage(); }
        else { this.settingsPage(); }
      }.width('100%').layoutWeight(1).padding({ left: 20, right: 20 })
      Row() {
        ForEach([0, 1, 2, 3], (value: number) => {
          Column({ space: 3 }) {
            Image(this.tab === value ? this.selectedIcons[value] : this.icons[value]).width(24).height(24)
            Text(this.labels[value]).fontSize(12).fontWeight(this.tab === value ? FontWeight.Medium : FontWeight.Normal).fontColor(this.tab === value ? '#FFBF69' : '#8B93A3')
          }.layoutWeight(1).height(60).justifyContent(FlexAlign.Center).onClick(() => { this.selectTab(value); }).id('tab' + value)
        })
      }.width('100%').padding({ top: 8, bottom: 6 }).backgroundColor('#16191F').border({ width: { top: 0.5 }, color: '#2B303A' })
    }.width('100%').height('100%').backgroundColor('#101114')
      .onAreaChange((_old: Area, current: Area) => { this.viewport = Number(current.width); })
  }
}
