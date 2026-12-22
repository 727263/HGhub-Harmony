import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Card, Progress, Settings } from '../models/Models';
export class Library {
  private static store: preferences.Preferences;
  static async init(context: common.Context): Promise<void> {
    Library.store = await preferences.getPreferences(context, 'hghub_library');
  }
  static activeSource(): string { return Library.store.getSync('activeSource', '') as string; }
  static async selectSource(id: string): Promise<void> { await Library.store.put('activeSource', id); await Library.store.flush(); }
  static favorites(): Card[] { const items = JSON.parse(Library.store.getSync('favorites', '[]') as string) as Card[]; items.forEach(item => { item.id = String(item.id); item.sourceId = item.sourceId || 'legacy.unknown'; }); return items; }
  static history(): Progress[] { const items = JSON.parse(Library.store.getSync('history', '[]') as string) as Progress[]; items.forEach(item => { item.id = String(item.id); item.sourceId = item.sourceId || 'legacy.unknown'; }); return items; }
  static settings(): Settings {
    return JSON.parse(Library.store.getSync('settings', '{"autoPlay":true,"autoNext":true,"rememberPosition":true,"gridColumns":0}') as string) as Settings;
  }
  static async updateSettings(value: Settings): Promise<void> {
    await Library.store.put('settings', JSON.stringify(value));
    await Library.store.flush();
  }
  static async clearHistory(): Promise<void> {
    await Library.store.put('history', '[]');
    await Library.store.flush();
  }
  static async toggle(card: Card): Promise<boolean> {
    const old = Library.favorites();
    const exists = old.some((item: Card) => item.id === card.id && item.sourceId === card.sourceId);
    const next = exists ? old.filter((item: Card) => item.id !== card.id || item.sourceId !== card.sourceId) : [card, ...old];
    await Library.store.put('favorites', JSON.stringify(next));
    await Library.store.flush();
    return !exists;
  }
  static async save(item: Progress): Promise<void> {
    const next = [item, ...Library.history().filter((p: Progress) => p.id !== item.id || p.sourceId !== item.sourceId)].slice(0, 100);
    await Library.store.put('history', JSON.stringify(next));
    await Library.store.flush();
  }
}
