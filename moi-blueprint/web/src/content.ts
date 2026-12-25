import { supabase } from './supabase';

export const PLATFORMS = ['instagram', 'facebook', 'tiktok', 'youtube', 'threads', 'google_business', 'website'] as const;
export type Platform = (typeof PLATFORMS)[number];

export const PLATFORM_LABEL: Record<Platform, string> = {
  instagram: 'Instagram',
  facebook: 'Facebook',
  tiktok: 'TikTok',
  youtube: 'YouTube',
  threads: 'Threads',
  google_business: 'Google Business',
  website: 'Website',
};

// Same slug the database uses for utm_source (core.platform_slug).
const UTM_SOURCE: Record<Platform, string> = {
  instagram: 'instagram',
  facebook: 'facebook',
  tiktok: 'tiktok',
  youtube: 'youtube',
  threads: 'threads',
  google_business: 'google_business',
  website: 'website',
};

export const LANGUAGES = ['en', 'es', 'vi'] as const;
export type Language = (typeof LANGUAGES)[number];

export const GOALS = ['awareness', 'engagement', 'consideration', 'conversion'] as const;
export type Goal = (typeof GOALS)[number];
export const GOAL_LABEL: Record<Goal, string> = {
  awareness: 'Nhận biết',
  engagement: 'Tương tác',
  consideration: 'Cân nhắc',
  conversion: 'Đặt lịch',
};

export const STATUS_LABEL: Record<string, string> = {
  idea: 'Ý tưởng',
  planning: 'Lên kế hoạch',
  producing: 'Đang làm',
  review: 'Chờ duyệt',
  approved: 'Đã duyệt',
  scheduled: 'Đã lên lịch',
  published: 'Đã đăng',
  rejected: 'Bị trả lại',
  failed: 'Đăng lỗi',
  archived: 'Lưu trữ',
};

export function isPlatform(v: unknown): v is Platform {
  return typeof v === 'string' && (PLATFORMS as readonly string[]).includes(v);
}
export function isLanguage(v: unknown): v is Language {
  return typeof v === 'string' && (LANGUAGES as readonly string[]).includes(v);
}
export function isGoal(v: unknown): v is Goal {
  return typeof v === 'string' && (GOALS as readonly string[]).includes(v);
}

export interface CalendarEntry {
  versionId: string;
  itemId: string;
  itemCode: string;
  title: string;
  platform: Platform;
  language: string;
  trackingCode: string;
  versionStatus: string;
  publicationStatus: string | null;
  requiresMedicalReview: boolean;
  slotAt: string;
}

export interface ItemDraft {
  id: string | null;
  code: string | null;
  title: string;
  goal: Goal | '';
  campaignId: string;
  keyMessage: string;
  cta: string;
  requiresMedicalReview: boolean;
  dueOn: string;
  status: string;
  ownerId: string | null;
}

export interface VersionDraft {
  id: string | null;
  platform: Platform;
  language: Language;
  label: string;
  caption: string;
  hashtags: string;
  destinationUrl: string;
  utmMedium: 'organic' | 'paid';
  plannedAt: string | null;
  trackingCode: string | null;
  utmCampaign: string | null;
  status: string;
}

export interface Campaign {
  id: string;
  name: string;
  utmCampaign: string;
}

export interface ItemSummary {
  id: string;
  code: string;
  title: string;
  status: string;
}

const db = () => supabase.schema('content');

function str(v: unknown): string {
  return typeof v === 'string' ? v : '';
}
function strOrNull(v: unknown): string | null {
  return typeof v === 'string' ? v : null;
}

export function emptyItem(): ItemDraft {
  return {
    id: null,
    code: null,
    title: '',
    goal: '',
    campaignId: '',
    keyMessage: '',
    cta: '',
    requiresMedicalReview: true,
    dueOn: '',
    status: 'producing',
    ownerId: null,
  };
}

export function emptyVersion(platform: Platform = 'instagram'): VersionDraft {
  return {
    id: null,
    platform,
    language: 'en',
    label: 'A',
    caption: '',
    hashtags: '',
    destinationUrl: '',
    utmMedium: 'organic',
    plannedAt: null,
    trackingCode: null,
    utmCampaign: null,
    status: 'producing',
  };
}

/** Same link the database builds in content.tracked_url, for preview before saving. */
export function trackedUrl(v: VersionDraft, trackingCode: string | null, utmCampaign: string | null): string | null {
  const url = v.destinationUrl.trim();
  if (!url || !trackingCode) return null;
  const sep = url.includes('?') ? '&' : '?';
  const campaign = utmCampaign ? `&utm_campaign=${utmCampaign}` : '';
  return `${url}${sep}utm_source=${UTM_SOURCE[v.platform]}&utm_medium=${v.utmMedium}${campaign}&utm_content=${trackingCode.toLowerCase()}`;
}

export function parseHashtags(text: string): string[] {
  return text
    .split(/[\s,]+/)
    .map((t) => t.trim().replace(/^#*/, ''))
    .filter((t) => t.length > 0)
    .map((t) => `#${t}`);
}

export async function listCalendar(fromIso: string, toIso: string): Promise<CalendarEntry[]> {
  const { data, error } = await db()
    .from('calendar_entries')
    .select('*')
    .gte('slot_at', fromIso)
    .lt('slot_at', toIso)
    .order('slot_at');
  if (error) throw new Error(error.message);
  const out: CalendarEntry[] = [];
  for (const r of data ?? []) {
    if (!isPlatform(r.platform)) continue;
    out.push({
      versionId: str(r.version_id),
      itemId: str(r.item_id),
      itemCode: str(r.item_code),
      title: str(r.title),
      platform: r.platform,
      language: str(r.language),
      trackingCode: str(r.tracking_code),
      versionStatus: str(r.version_status),
      publicationStatus: strOrNull(r.publication_status),
      requiresMedicalReview: r.requires_medical_review === true,
      slotAt: str(r.slot_at),
    });
  }
  return out;
}

/** Items still in the works, newest first — the "no time yet" list beside the calendar. */
export async function listOpenItems(limit = 30): Promise<ItemSummary[]> {
  const { data, error } = await db()
    .from('content_items')
    .select('id, code, title, status')
    .in('status', ['idea', 'planning', 'producing', 'review', 'rejected'])
    .order('created_at', { ascending: false })
    .limit(limit);
  if (error) throw new Error(error.message);
  return (data ?? []).map((r) => ({ id: str(r.id), code: str(r.code), title: str(r.title), status: str(r.status) }));
}

export async function listCampaigns(): Promise<Campaign[]> {
  const { data, error } = await db().from('campaigns').select('id, name, utm_campaign').order('name');
  if (error) throw new Error(error.message);
  return (data ?? []).map((r) => ({ id: str(r.id), name: str(r.name), utmCampaign: str(r.utm_campaign) }));
}

export async function loadItem(id: string): Promise<{ item: ItemDraft; versions: VersionDraft[] }> {
  const it = await db()
    .from('content_items')
    .select('id, code, title, goal, campaign_id, key_message, cta, requires_medical_review, due_on, status, owner_id')
    .eq('id', id)
    .single();
  if (it.error) throw new Error(it.error.message);
  const r = it.data;
  const item: ItemDraft = {
    id: str(r.id),
    code: str(r.code),
    title: str(r.title),
    goal: isGoal(r.goal) ? r.goal : '',
    campaignId: str(r.campaign_id),
    keyMessage: str(r.key_message),
    cta: str(r.cta),
    requiresMedicalReview: r.requires_medical_review === true,
    dueOn: str(r.due_on),
    status: str(r.status),
    ownerId: strOrNull(r.owner_id),
  };

  const vs = await db()
    .from('content_versions')
    .select('id, platform, language, label, caption, hashtags, destination_url, utm_medium, planned_at, tracking_code, utm_campaign, status')
    .eq('content_item_id', id)
    .order('created_at');
  if (vs.error) throw new Error(vs.error.message);
  const versions: VersionDraft[] = [];
  for (const v of vs.data ?? []) {
    if (!isPlatform(v.platform)) continue;
    versions.push({
      id: str(v.id),
      platform: v.platform,
      language: isLanguage(v.language) ? v.language : 'en',
      label: str(v.label) || 'A',
      caption: str(v.caption),
      hashtags: Array.isArray(v.hashtags) ? v.hashtags.filter((h): h is string => typeof h === 'string').join(' ') : '',
      destinationUrl: str(v.destination_url),
      utmMedium: v.utm_medium === 'paid' ? 'paid' : 'organic',
      plannedAt: strOrNull(v.planned_at),
      trackingCode: strOrNull(v.tracking_code),
      utmCampaign: strOrNull(v.utm_campaign),
      status: str(v.status),
    });
  }
  return { item, versions };
}

function itemRow(item: ItemDraft, status: string) {
  return {
    title: item.title.trim(),
    goal: item.goal || null,
    campaign_id: item.campaignId || null,
    key_message: item.keyMessage.trim() || null,
    cta: item.cta.trim() || null,
    requires_medical_review: item.requiresMedicalReview,
    due_on: item.dueOn || null,
    status,
  };
}

function versionRow(v: VersionDraft, status: string) {
  return {
    platform: v.platform,
    language: v.language,
    label: v.label.trim().toUpperCase() || 'A',
    caption: v.caption,
    hashtags: parseHashtags(v.hashtags),
    destination_url: v.destinationUrl.trim() || null,
    utm_medium: v.utmMedium,
    planned_at: v.plannedAt,
    status,
  };
}

/**
 * Saves an item and its versions. `submit` sends everything to review; otherwise versions
 * keep their status (new ones start as 'producing').
 */
export async function saveItem(args: {
  tenantId: string;
  userId: string;
  item: ItemDraft;
  versions: VersionDraft[];
  removedVersionIds: string[];
  submit: boolean;
}): Promise<string> {
  const { tenantId, userId, item, versions, removedVersionIds, submit } = args;
  const itemStatus = submit ? 'review' : item.id ? item.status : 'producing';

  let itemId = item.id;
  if (!itemId) {
    // Creators may only insert drafts (RLS); a new item moves to review after its versions are saved.
    const ins = await db()
      .from('content_items')
      .insert({ ...itemRow(item, 'producing'), tenant_id: tenantId, owner_id: userId })
      .select('id')
      .single();
    if (ins.error) throw new Error(ins.error.message);
    itemId = str(ins.data.id);
  } else {
    const upd = await db().from('content_items').update(itemRow(item, itemStatus)).eq('id', itemId);
    if (upd.error) throw new Error(upd.error.message);
  }

  for (const id of removedVersionIds) {
    const del = await db().from('content_versions').delete().eq('id', id);
    if (del.error) throw new Error(del.error.message);
  }

  for (const v of versions) {
    const status = submit ? 'review' : v.id ? v.status : 'producing';
    if (v.id) {
      const upd = await db().from('content_versions').update(versionRow(v, status)).eq('id', v.id);
      if (upd.error) throw new Error(upd.error.message);
    } else {
      const ins = await db()
        .from('content_versions')
        .insert({ ...versionRow(v, status), tenant_id: tenantId, content_item_id: itemId });
      if (ins.error) throw new Error(ins.error.message);
    }
  }

  if (!item.id && itemStatus !== 'producing') {
    const upd = await db().from('content_items').update({ status: itemStatus }).eq('id', itemId);
    if (upd.error) throw new Error(upd.error.message);
  }
  return itemId;
}
