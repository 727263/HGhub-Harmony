export interface Card {
  id: string; sourceId: string; title: string; cover: string;
  episode_count: number; total_episodes: number; badge?: string;
  durationSec?: number; publishedAt?: number; authorName?: string;
}
export interface Episode { id: string; index: number; label?: string; title?: string; locked?: boolean; }
export interface Playlist { id: string; label?: string; episodes: Episode[]; next?: string | null; }
export interface Detail extends Card { description: string; playlists: Playlist[]; }
export interface Page { items: Card[]; next?: string | null; }
export interface Progress {
  id: string; sourceId: string; title: string; cover: string; episode: number;
  episodeId?: string; playlistId?: string; seconds: number; updated: number;
}
export interface PlayerRoute { id: string; sourceId: string; }
export interface Settings { autoPlay: boolean; autoNext: boolean; rememberPosition: boolean; gridColumns: number; }
export interface PluginError { code?: string; message: string; }
export interface SettingOption { value: string; label: string; }
export interface PluginSetting {
  key: string; type: string; label: string; description?: string;
  default?: string | boolean | number; placeholder?: string; min?: number; max?: number; options?: SettingOption[];
}
export interface Requirement { type: string; name: string; }
export interface PluginMeta {
  id: string; name: string; version: string; description?: string; kind: string;
  homepage?: string; updateUrl?: string; settings: PluginSetting[]; requires?: Requirement[];
}
export interface PluginInfo {
  meta: PluginMeta; enabled: boolean; source?: string; status: string;
  methods: string[]; error?: PluginError; endpoint?: Endpoint;
}
export interface Endpoint { id: string; label?: string; url?: string; }
export interface Category { id: string; label: string; }
export interface ImportItem {
  key: string; id: string; name: string; version: string; description: string;
  source: string; installedVersion?: string; error?: PluginError;
}
export interface ImportPreview { token: string; name: string; description: string; items: ImportItem[]; }
export interface ImportOutcome { id: string; plugin?: PluginInfo; error?: PluginError; }
export interface ImportReport { items: ImportOutcome[]; }
export interface ResourceRef { url: string; headers?: Record<string, string>; transform?: Object; }
export interface HppAuthor { name: string; }
export interface HppCard {
  id: string; title: string; cover?: string | ResourceRef; description?: string;
  episodeCount?: number; totalEpisodes?: number; badge?: string; year?: number;
  durationSec?: number; publishedAt?: number; author?: HppAuthor;
}
export interface HppPage { items: HppCard[]; next?: string | null; }
export interface Section { id: string; title: string; items: HppCard[]; }
export interface HomePage { items: Section[]; next?: string | null; }
export interface HppDetail extends HppCard { playlists: Playlist[]; }
export interface EpisodePage { items: Episode[]; next?: string | null; }
export interface StreamChoice { index: number; label?: string; height?: number; codec?: string; }
export interface PlaybackSource { streams: StreamChoice[]; streamIndex: number; }
export interface PlaybackChoices { source: PlaybackSource; }
export interface Playback { url: string; sessionId: string; version: number; format: string; choices: PlaybackChoices; }
export interface AssetResult { sessionId: string; urls: string[]; }
export interface PluginArgs {
  id?: string; query?: string; cursor?: string; limit?: number; categoryId?: string;
  sectionId?: string; mediaId?: string; playlistId?: string; episodeId?: string; reason?: string;
}
export interface HppParams {
  mode?: string; url?: string; target?: string;
  id?: string; code?: string; source?: string; installOnly?: boolean;
  enabled?: boolean; method?: string; args?: PluginArgs; requestId?: string;
  locations?: string[]; token?: string; selected?: string[]; allowDowngrade?: boolean;
  assets?: (string | ResourceRef)[]; sessionId?: string; key?: string;
  value?: string | boolean | number; endpointId?: string; refresh?: boolean;
  streamIndex?: number;
}
export interface BridgeResult<T> { ok: boolean; value: T; error?: PluginError; }
