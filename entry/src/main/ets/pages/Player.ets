import { router, window } from '@kit.ArkUI';
import { Api } from '../services/Api';
import { Plugins } from '../services/Plugins';
import { Library } from '../services/Library';
import { playbackScreen } from '../services/PlaybackScreen';
import { Card, Detail, Episode, Playlist, PlayerRoute, Settings, StreamChoice } from '../models/Models';
@Entry
@Component
struct Player {
  @State title: string = '';
  @State episodes: Episode[] = [];
  @State playlists: Playlist[] = [];
  @State playlistId: string = '';
  @State episodeId: string = '';
  @State episode: number = 1;
  @State source: string = '';
  @State loading: boolean = true;
  @State error: string = '';
  @State favorite: boolean = false;
  @State picking: boolean = false;
  @State moreEpisodes: boolean = false;
  @State loadingEpisodes: boolean = false;
  @State streams: StreamChoice[] = [];
  @State streamIndex: number = 0;
  @State streamPanelVisible: boolean = false;
  @State orientation: window.Orientation = window.Orientation.AUTO_ROTATION;
  @State wide: boolean = false;
  private fallbackAttempts: number = 0;
  private refreshed: boolean = false;
  @State prefs: Settings = { autoPlay: true, autoNext: true, rememberPosition: true, gridColumns: 0 };
  private controller: VideoController = new VideoController();
  private detail?: Detail;
  private videoId: string = '';
  private sourceId: string = '';
  private sessionId: string = '';
  private seconds: number = 0;
  private resume: number = 0;
  private generation: number = 0;
  private savedAt: number = 0;
  private pageVisible: boolean = false;

  private onPlaybackStart(): void {
    if (!this.pageVisible || !this.source || this.loading) {
      this.controller.pause();
      return;
    }
    playbackScreen.setPlaying(true);
  }

  private pausePlayer(): void {
    playbackScreen.setPlaying(false);
    this.controller.pause();
  }

  aboutToAppear(): void {
    this.prefs = Library.settings();
    const route = router.getParams() as PlayerRoute;
    this.videoId = route.id; this.sourceId = route.sourceId;
    const history = Library.history().find(item => item.id === this.videoId && item.sourceId === this.sourceId);
    if (history && this.prefs.rememberPosition) {
      this.episode = history.episode; this.resume = history.seconds;
      this.episodeId = history.episodeId || ''; this.playlistId = history.playlistId || '';
    }
    this.favorite = Library.favorites().some(item => item.id === this.videoId && item.sourceId === this.sourceId);
    this.boot();
  }
  private async boot(retry: boolean = true): Promise<void> {
    this.loading = true; this.error = '';
    const stamp = ++this.generation;
    try {
      const detail = await Api.detail(this.sourceId, this.videoId);
      if (stamp !== this.generation) { return; }
      this.detail = detail;
      this.title = this.detail.title; this.playlists = this.detail.playlists;
      const playlist = this.playlists.find(item => item.id === this.playlistId) || this.playlists[0];
      if (!playlist) { throw new Error('插件没有返回播放列表'); }
      this.playlistId = playlist.id; this.episodes = playlist.episodes; this.moreEpisodes = !!playlist.next;
      if (!this.episodes.length && this.moreEpisodes) { await this.loadEpisodes(); }
      if (stamp !== this.generation) { return; }
      const episode = this.episodes.find(item => item.id === this.episodeId) ||
        this.episodes.find(item => item.index === this.episode);
      if (!episode && !this.moreEpisodes && (this.episodeId || this.episode > 1)) {
        if (retry) { await this.boot(false); return; }
        throw new Error('本次列表没有第 ' + this.episode + ' 集，已保留进度，请重新加载。');
      }
      const target = episode || this.episodes[0];
      if (!target) { throw new Error('插件没有返回可播放的分集'); }
      await this.play(target, true);
    } catch (e) {
      if (stamp === this.generation) { this.error = (e as Error).message; this.loading = false; }
    }
  }
  private async save(): Promise<void> {
    if (!this.detail || !this.source || !this.episodeId) { return; }
    await Library.save({ id: this.videoId, sourceId: this.sourceId, title: this.title, cover: this.detail.cover,
      episode: this.episode, episodeId: this.episodeId, playlistId: this.playlistId,
      seconds: this.seconds, updated: Date.now() });
  }
  private async play(ep: Episode, restore: boolean = false, streamIndex: number = 0,
    fallback: boolean = false, refresh: boolean = false): Promise<void> {
    if (ep.locked) { this.error = '这一集暂时不可播放'; return; }
    const stamp = ++this.generation;
    await this.save();
    if (stamp !== this.generation) { return; }
    this.pausePlayer(); this.source = ''; this.loading = true; this.error = '';
    if (this.episodeId !== ep.id || refresh) { this.streams = []; }
    this.episodeId = ep.id; this.episode = ep.index;
    this.streamIndex = streamIndex;
    if (!fallback || refresh) { this.fallbackAttempts = 0; this.refreshed = refresh; }
    if (!restore) { this.resume = 0; }
    this.seconds = this.resume;
    this.picking = false;
    Plugins.release(this.sessionId); this.sessionId = '';
    try {
      const info = await Api.play(this.sourceId, this.videoId, this.playlistId, ep.id, streamIndex, refresh);
      if (stamp !== this.generation) { Plugins.release(info.sessionId); return; }
      if (!info.url || !/^http:\/\/127\.0\.0\.1:/.test(info.url)) { throw new Error('插件没有返回有效的播放会话'); }
      this.streams = info.choices.source.streams;
      this.sessionId = info.sessionId;
      // The native layer returns 0 immediately for streams that do not need buffering.
      const status = await Plugins.request<number>('media.prime', { sessionId: info.sessionId });
      if (stamp !== this.generation) { return; }
      if (status !== 0 && (status < 200 || status >= 300)) {
        Plugins.release(this.sessionId); this.sessionId = '';
        this.retryStream(status);
        return;
      }
      this.source = info.url;
    } catch (e) {
      if (stamp === this.generation) {
        Plugins.release(this.sessionId); this.sessionId = '';
        this.error = (e as Error).message;
      }
    }
    finally { if (stamp === this.generation) { this.loading = false; } }
  }
  private playbackError(): void {
    playbackScreen.setPlaying(false);
    if (this.loading || !this.source) { return; }
    this.retryStream(0);
  }
  private retryStream(status: number): void {
    const next = this.streams.find(item => item.index > this.streamIndex);
    const ep = this.episodes.find(item => item.id === this.episodeId);
    const expired = status === 401 || status === 403 || status === 410;
    if (next && ep && this.fallbackAttempts < 2 && !(expired && !this.refreshed && this.fallbackAttempts > 0)) {
      this.fallbackAttempts++;
      this.resume = this.seconds;
      this.play(ep, true, next.index, true);
    } else if (ep && !this.refreshed) {
      this.resume = this.seconds;
      this.play(ep, true, 0, true, true);
    } else {
      this.error = status > 0 ? '第 ' + this.episode + ' 集加载失败（' + status + '），请稍后重新加载。' :
        '当前播放线路不可用，请重新加载或选择其他线路。';
    }
  }
  private chooseStream(stream: StreamChoice): void {
    const ep = this.episodes.find(item => item.id === this.episodeId);
    if (ep) { this.picking = false; this.resume = this.seconds; this.play(ep, true, stream.index); }
  }
  private async loadEpisodes(): Promise<void> {
    if (this.loadingEpisodes) { return; }
    const playlist = this.playlists.find(item => item.id === this.playlistId);
    if (!playlist || !playlist.next) { return; }
    this.loadingEpisodes = true;
    try {
      const page = await Api.episodes(this.sourceId, this.videoId, playlist);
      const seen = playlist.episodes.map(item => item.id);
      playlist.episodes = [...playlist.episodes, ...page.items.filter(item => !seen.includes(item.id))];
      this.moreEpisodes = !!page.next && page.next !== playlist.next;
      playlist.next = this.moreEpisodes ? page.next : null;
      if (this.playlistId === playlist.id) { this.episodes = playlist.episodes; }
    } catch (e) { this.error = (e as Error).message; }
    finally { this.loadingEpisodes = false; }
  }
  private async selectPlaylist(playlist: Playlist): Promise<void> {
    if (this.playlistId === playlist.id || this.loading) { return; }
    await this.save();
    this.pausePlayer(); this.source = ''; this.resume = 0;
    this.playlistId = playlist.id; this.episodes = playlist.episodes; this.moreEpisodes = !!playlist.next;
    if (!this.episodes.length && this.moreEpisodes) { await this.loadEpisodes(); }
    if (this.episodes.length) { this.play(this.episodes[0]); }
  }
  private async step(delta: number): Promise<void> {
    const index = this.episodes.findIndex(ep => ep.id === this.episodeId);
    if (delta > 0 && index === this.episodes.length - 1 && this.moreEpisodes) { await this.loadEpisodes(); }
    const next = this.episodes[index + delta];
    if (next && !this.loading) { this.play(next); }
  }
  onPageShow(): void {
    this.pageVisible = true;
    playbackScreen.setPlayerOrientation(this.orientation);
  }
  onPageHide(): void {
    this.pageVisible = false;
    playbackScreen.setPlayerOrientation();
    this.pausePlayer();
    this.save();
  }
  aboutToDisappear(): void {
    this.pageVisible = false;
    playbackScreen.setPlayerOrientation();
    playbackScreen.setPlaying(false);
    this.generation++;
    this.controller.stop();
    Plugins.release(this.sessionId);
  }
  @Builder
  rotationButton(label: string, mode: window.Orientation, key: string) {
    Button(label).height(36).width(48).fontSize(13).padding(0)
      .fontColor(this.orientation === mode ? '#17191F' : '#DDE1E8')
      .backgroundColor(this.orientation === mode ? '#FFBF69' : Color.Transparent)
      .accessibilityText((label === '自动' ? '跟随手机旋转' : '锁定' + label) + (this.orientation === mode ? '，已选中' : ''))
      .onClick(() => {
        this.orientation = mode;
        playbackScreen.setPlayerOrientation(mode);
      }).id(key)
  }
  @Builder
  secondaryControls() {
    if (this.streams.length > 1) {
      Button('线路 ' + (this.streamIndex + 1) + ' · 切换').height(40).fontSize(14).fontColor('#FFBF69').backgroundColor('#30343C')
        .onClick(() => { this.streamPanelVisible = true; this.picking = true; }).id('pickStream')
    }
    Button(this.favorite ? '已收藏' : '收藏').height(40).fontSize(14).fontColor('#17191F').backgroundColor('#FFBF69')
      .onClick(async () => {
        if (this.detail) {
          const card: Card = { id: this.videoId, sourceId: this.sourceId, title: this.title, cover: this.detail.cover,
            episode_count: this.detail.episode_count, total_episodes: this.detail.total_episodes };
          this.favorite = await Library.toggle(card);
        }
      }).id('toggleFavorite')
  }
  @Builder
  pickerPanel() {
    if (this.streamPanelVisible) { this.streamPanel(); }
    else { this.episodePanel(); }
  }
  @Builder
  streamPanel() {
    Scroll() {
      Column({ space: 10 }) {
        ForEach(this.streams, (stream: StreamChoice) => {
          Button((this.streamIndex === stream.index ? '✓  ' : '') + (stream.label || (stream.height ? stream.height + 'P' : '线路 ' + (stream.index + 1))) + ' · ' + (stream.index + 1))
            .width('100%').height(44).fontSize(14).fontColor('#F3F4F6')
            .backgroundColor(this.streamIndex === stream.index ? '#685139' : '#30343C')
            .onClick(() => { this.chooseStream(stream); })
        }, (stream: StreamChoice) => stream.index.toString())
      }.padding(20).width('100%')
    }.width('100%').height('100%')
  }
  @Builder
  episodePanel() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.playlists.length > 1) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.playlists, (playlist: Playlist) => {
              Button(playlist.label || playlist.id).height(38).margin(5).fontSize(13)
                .backgroundColor(this.playlistId === playlist.id ? '#685139' : '#30343C').fontColor('#FFFFFF')
                .onClick(() => { this.selectPlaylist(playlist); })
            }, (playlist: Playlist) => playlist.id)
          }.width('100%')
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.episodes, (ep: Episode) => {
            Button(ep.label || ep.index.toString()).constraintSize({ minWidth: 56, maxWidth: 180 }).height(44).margin(5).fontSize(14)
              .backgroundColor(ep.id === this.episodeId ? '#FFBF69' : '#30343C')
              .fontColor(ep.id === this.episodeId ? '#17191F' : '#FFFFFF').enabled(!ep.locked)
              .onClick(() => { this.play(ep); })
          }, (ep: Episode) => ep.id)
        }.width('100%')
        if (this.moreEpisodes) {
          Button(this.loadingEpisodes ? '正在加载…' : '加载更多分集').height(40).fontColor('#FFBF69').backgroundColor('#30343C')
            .enabled(!this.loadingEpisodes).onClick(() => { this.loadEpisodes(); })
        }
      }.padding(16).width('100%')
    }.width('100%').height('100%')
  }
  build() {
    Column({ space: this.wide ? 5 : 12 }) {
      Row() {
        Button('‹ 返回').height(38).fontSize(14).backgroundColor('#20242D').fontColor('#DDE1E8').onClick(() => { router.back(); })
        Text(this.title || '正在读取详情').fontColor('#FFFFFF').fontSize(17).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).margin({ left: 10, right: 8 })
        Row() {
          this.rotationButton('自动', window.Orientation.AUTO_ROTATION, 'rotateAuto')
          this.rotationButton('横屏', window.Orientation.AUTO_ROTATION_LANDSCAPE, 'rotateLandscape')
          this.rotationButton('竖屏', window.Orientation.PORTRAIT, 'rotatePortrait')
        }.padding(2).backgroundColor('#20242D').borderRadius(20)
      }.width('100%').padding({ left: 16, right: 16 })
      Stack() {
        if (this.source.length > 0) {
          Video({ src: this.source, controller: this.controller })
            .width('100%').height('100%').autoPlay(this.prefs.autoPlay).controls(true).objectFit(ImageFit.Contain)
            .onStart(() => { this.onPlaybackStart(); })
            .onPause(() => { playbackScreen.setPlaying(false); })
            .onStop(() => { playbackScreen.setPlaying(false); })
            .onFullscreenChange(() => {
              if (this.pageVisible) { playbackScreen.setPlayerOrientation(this.orientation); }
            })
            .onPrepared(() => { if (this.resume > 0) { this.controller.setCurrentTime(this.resume, SeekMode.Accurate); this.resume = 0; } })
            .onUpdate((event) => {
              if (event) { this.seconds = event.time; }
              if (Date.now() - this.savedAt > 5000) { this.savedAt = Date.now(); this.save(); }
            })
            .onFinish(() => {
              playbackScreen.setPlaying(false);
              if (this.prefs.autoNext && !this.loading && !this.error && this.seconds > 1) { this.step(1); }
            })
            .onError(() => { this.playbackError(); })
        }
        if (this.loading) { LoadingProgress().width(48).height(48).color('#FFBF69') }
        if (this.error.length > 0) {
          Column({ space: 16 }) {
            Text(this.error).fontColor('#FFFFFF').textAlign(TextAlign.Center).lineHeight(23)
            Button('重新加载').backgroundColor('#FFBF69').fontColor('#191C22').onClick(() => {
              const ep = this.episodes.find(item => item.id === this.episodeId);
              if (this.detail && ep) {
                this.resume = this.seconds;
                this.play(ep, true, 0, false, true);
              } else { this.boot(); }
            })
            if (this.streams.length > 1) {
              Button('选择其他线路').backgroundColor('#30343C').fontColor('#FFBF69').onClick(() => { this.streamPanelVisible = true; this.picking = true; })
            }
          }.padding(24).backgroundColor('#CC17191F')
        }
      }.width('100%').layoutWeight(1).backgroundColor('#000000')
      Row({ space: 10 }) {
        Button('上一集').height(42).fontSize(14).layoutWeight(1).backgroundColor('#20242D').fontColor('#DDE1E8')
          .onClick(() => { this.step(-1); }).enabled(!this.loading && this.episodes.findIndex(item => item.id === this.episodeId) > 0)
        Button('第 ' + this.episode + ' 集 · 选集').height(42).fontSize(14).layoutWeight(1.4).backgroundColor('#30343C').fontColor('#FFBF69')
          .onClick(() => { this.streamPanelVisible = false; this.picking = true; }).id('pickEpisode')
        Button('下一集').height(42).fontSize(14).layoutWeight(1).backgroundColor('#20242D').fontColor('#DDE1E8')
          .onClick(() => { this.step(1); }).enabled(!this.loading && (this.moreEpisodes || this.episodes.findIndex(item => item.id === this.episodeId) < this.episodes.length - 1))
        if (this.wide) { this.secondaryControls(); }
      }.width('100%').padding({ left: 16, right: 16 })
      if (!this.wide) {
        Row({ space: 12 }) {
          this.secondaryControls()
        }.justifyContent(FlexAlign.Center).width('100%')
      }
    }.padding({ top: this.wide ? 4 : 12, bottom: this.wide ? 4 : 12 }).width('100%').height('100%').backgroundColor('#101114')
      .onSizeChange((_, size) => {
        const width = Number(size.width);
        this.wide = width > Number(size.height) && width >= 540;
      })
      .bindSheet($$this.picking, this.pickerPanel(), { height: SheetSize.MEDIUM,
        title: { title: this.streamPanelVisible ? '选择播放线路' : '选择集数与播放列表', subtitle: this.title }, backgroundColor: '#191C22' })
  }
}
