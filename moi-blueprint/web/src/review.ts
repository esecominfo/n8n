import { isPlatform, type Platform } from './content';
import type { Role } from './nav';
import { supabase } from './supabase';

export type Decision = 'pending' | 'approved' | 'rejected';
export type ApprovalType = 'marketing' | 'medical';

export interface ReviewItem {
  versionId: string;
  itemId: string;
  itemCode: string;
  title: string;
  keyMessage: string;
  cta: string;
  requiresMedicalReview: boolean;
  ownerId: string | null;
  platform: Platform;
  language: string;
  trackingCode: string;
  caption: string;
  hashtags: string[];
  trackedUrl: string | null;
  plannedAt: string | null;
  status: string;
  revision: number;
  updatedAt: string;
  marketing: Decision;
  marketingReason: string | null;
  medical: Decision;
  medicalReason: string | null;
  compliance: 'pass' | 'warn' | 'block' | null;
}

function str(v: unknown): string {
  return typeof v === 'string' ? v : '';
}
function strOrNull(v: unknown): string | null {
  return typeof v === 'string' ? v : null;
}
function decision(v: unknown): Decision {
  return v === 'approved' || v === 'rejected' ? v : 'pending';
}

function toItem(r: Record<string, unknown>): ReviewItem | null {
  if (!isPlatform(r.platform)) return null;
  const c = r.compliance_result;
  return {
    versionId: str(r.version_id),
    itemId: str(r.item_id),
    itemCode: str(r.item_code),
    title: str(r.title),
    keyMessage: str(r.key_message),
    cta: str(r.cta),
    requiresMedicalReview: r.requires_medical_review === true,
    ownerId: strOrNull(r.owner_id),
    platform: r.platform,
    language: str(r.language),
    trackingCode: str(r.tracking_code),
    caption: str(r.caption),
    hashtags: Array.isArray(r.hashtags) ? r.hashtags.filter((h): h is string => typeof h === 'string') : [],
    trackedUrl: strOrNull(r.tracked_url),
    plannedAt: strOrNull(r.planned_at),
    status: str(r.status),
    revision: typeof r.revision === 'number' ? r.revision : 1,
    updatedAt: str(r.updated_at),
    marketing: decision(r.marketing_decision),
    marketingReason: strOrNull(r.marketing_reason),
    medical: decision(r.medical_decision),
    medicalReason: strOrNull(r.medical_reason),
    compliance: c === 'pass' || c === 'warn' || c === 'block' ? c : null,
  };
}

export async function listReview(statuses: string[], itemId?: string): Promise<ReviewItem[]> {
  let q = supabase.schema('content').from('review_items').select('*').in('status', statuses);
  if (itemId) q = q.eq('item_id', itemId);
  const { data, error } = await q.order('planned_at', { ascending: true, nullsFirst: false }).limit(200);
  if (error) throw new Error(error.message);
  const out: ReviewItem[] = [];
  for (const r of data ?? []) {
    const it = toItem(r);
    if (it) out.push(it);
  }
  return out;
}

export async function decide(versionId: string, type: ApprovalType, d: 'approved' | 'rejected', reason: string): Promise<string> {
  const { data, error } = await supabase.schema('content').rpc('decide_version', {
    p_version_id: versionId,
    p_type: type,
    p_decision: d,
    p_reason: reason.trim() || null,
  });
  if (error) throw new Error(error.message);
  return str(data);
}

/** Which decisions this person may give on this post right now. */
export function decisionsFor(roles: readonly Role[], item: ReviewItem): ApprovalType[] {
  if (item.status !== 'review') return [];
  const out: ApprovalType[] = [];
  if (roles.includes('owner') || roles.includes('manager')) out.push('marketing');
  if (item.requiresMedicalReview && (roles.includes('owner') || roles.includes('medical_reviewer'))) out.push('medical');
  return out;
}

/** What still blocks this post, in plain words. */
export function waitingOn(item: ReviewItem): string[] {
  if (item.status !== 'review') return [];
  const out: string[] = [];
  if (item.marketing !== 'approved') out.push('duyệt marketing');
  if (item.requiresMedicalReview && item.medical !== 'approved') out.push('duyệt y khoa');
  return out;
}

const MESSAGES: [string, string][] = [
  ['A reason is required', 'Cần ghi lý do khi trả lại bài.'],
  ['Only the owner or a manager', 'Chỉ chủ spa hoặc quản lý được duyệt marketing.'],
  ['Only the owner or a medical reviewer', 'Chỉ chủ spa hoặc người duyệt y khoa được duyệt y khoa.'],
  ['Only posts waiting for review', 'Bài này không còn ở trạng thái chờ duyệt. Tải lại trang.'],
  ['does not need a medical review', 'Bài này không cần duyệt y khoa.'],
  ['no marketing approval', 'Thiếu duyệt marketing.'],
  ['needs medical approval', 'Thiếu duyệt y khoa.'],
  ['blocking compliance finding', 'Bài có lỗi tuân thủ nghiêm trọng, chưa duyệt được.'],
  ['Assets without valid consent', 'Có ảnh/video khách chưa có giấy đồng ý hợp lệ.'],
];

export function friendlyDecisionError(message: string): string {
  return MESSAGES.find(([k]) => message.includes(k))?.[1] ?? message;
}
