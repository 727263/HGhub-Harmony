import { Card } from '../models/Models';

function isClock(label: string): boolean {
  return /^(?:\d+:)?\d{1,2}:[0-5]\d$/.test(label);
}

export function cardDuration(card: Card): string {
  const seconds = Math.floor(card.durationSec || 0);
  if (seconds <= 0 || !Number.isFinite(seconds)) {
    const label = (card.badge || '').trim();
    return isClock(label) ? label : '';
  }
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor(seconds / 60) % 60;
  return (hours > 0 ? hours + ':' : '') + String(minutes).padStart(2, '0') + ':' +
    String(seconds % 60).padStart(2, '0');
}

function publicationAge(time: number): string {
  const seconds = Math.floor((Date.now() - time) / 1000);
  if (!Number.isFinite(time) || time <= 0 || seconds < 0) { return ''; }
  if (seconds >= 31536000) { return Math.floor(seconds / 31536000) + '年前'; }
  if (seconds >= 2592000) { return Math.floor(seconds / 2592000) + '个月前'; }
  if (seconds >= 86400) { return Math.floor(seconds / 86400) + '天前'; }
  if (seconds >= 3600) { return Math.floor(seconds / 3600) + '小时前'; }
  if (seconds >= 60) { return Math.floor(seconds / 60) + '分钟前'; }
  return '刚刚';
}

export function cardSubtitle(card: Card): string {
  const fields: string[] = [];
  const label = (card.badge || '').trim();
  const age = publicationAge(card.publishedAt || 0);
  if (age) { fields.push(age); }
  if (card.authorName) { fields.push(card.authorName); }
  if (label && label !== 'movie' && !isClock(label)) { fields.push(label); }
  else if (card.episode_count > 0) { fields.push('更新至 ' + card.episode_count + ' 集'); }
  return fields.length > 0 ? fields.join(' · ') : '查看详情';
}
