import { Card, Page, Detail, HppCard, HppPage, HppDetail, HomePage, EpisodePage, Playlist, Playback, Category, PluginArgs } from '../models/Models';
import { Plugins } from './Plugins';
export class Api {
  static card(item: HppCard, sourceId: string): Card {
    return { id: item.id, sourceId: sourceId, title: item.title,
      cover: typeof item.cover === 'string' ? item.cover : item.cover ? JSON.stringify(item.cover) : '',
      episode_count: item.episodeCount || 0, total_episodes: item.totalEpisodes || 0, badge: item.badge,
      durationSec: item.durationSec, publishedAt: item.publishedAt, authorName: item.author?.name?.trim() };
  }
  static async categories(sourceId: string): Promise<Category[]> {
    const info = await Plugins.info(sourceId);
    return info.methods.includes('catalog.getCategories') ? Plugins.call<Category[]>(sourceId, 'catalog.getCategories', {}) : [];
  }
  static async feed(sourceId: string, keyword: string, cursor?: string, categoryId?: string): Promise<Page> {
    if (!sourceId) { return { items: [], next: null }; }
    const info = await Plugins.info(sourceId);
    const args: PluginArgs = { limit: 30 };
    if (cursor) { args.cursor = cursor; }
    let method: string = '';
    if (keyword) {
      if (!info.methods.includes('search.search')) { throw new Error('这个插件没有提供搜索能力'); }
      method = 'search.search'; args.query = keyword;
    } else if (categoryId) { method = 'catalog.list'; args.categoryId = categoryId; }
    else if (info.methods.includes('home.getSections')) {
      const home = await Plugins.call<HomePage>(sourceId, 'home.getSections', args);
      const cards: Card[] = [];
      home.items.forEach(section => section.items.forEach(item => cards.push(Api.card(item, sourceId))));
      return { items: cards, next: home.next };
    } else if (info.methods.includes('feed.list')) { method = 'feed.list'; }
    else if (info.methods.includes('catalog.list')) {
      const cats = await Api.categories(sourceId);
      if (!cats.length) { throw new Error('插件没有返回可浏览的分类'); }
      method = 'catalog.list'; args.categoryId = cats[0].id;
    } else { throw new Error('这个插件没有首页，输入关键词搜索内容'); }
    const page = await Plugins.call<HppPage>(sourceId, method, args);
    return { items: page.items.map(item => Api.card(item, sourceId)), next: page.next };
  }
  static async detail(sourceId: string, id: string): Promise<Detail> {
    const detail = await Plugins.call<HppDetail>(sourceId, 'media.getDetail', { id: id });
    const card = Api.card(detail, sourceId);
    return { id: card.id, sourceId: sourceId, title: card.title, cover: card.cover,
      episode_count: card.episode_count, total_episodes: card.total_episodes,
      badge: card.badge, durationSec: card.durationSec, publishedAt: card.publishedAt, authorName: card.authorName,
      description: detail.description || '', playlists: detail.playlists };
  }
  static async episodes(sourceId: string, id: string, playlist: Playlist): Promise<EpisodePage> {
    const args: PluginArgs = { mediaId: id, playlistId: playlist.id, limit: 100 };
    if (playlist.next) { args.cursor = playlist.next; }
    return Plugins.call<EpisodePage>(sourceId, 'media.listEpisodes', args);
  }
  static play(sourceId: string, id: string, playlistId: string, episodeId: string, streamIndex: number = 0,
    refresh: boolean = false): Promise<Playback> {
    const args: PluginArgs = { mediaId: id, playlistId: playlistId, episodeId: episodeId };
    if (refresh) { args.reason = 'refresh'; }
    return Plugins.request<Playback>('media.prepare', {
      id: sourceId, args: args, requestId: Plugins.newRequestId(), streamIndex: streamIndex
    });
  }
}
