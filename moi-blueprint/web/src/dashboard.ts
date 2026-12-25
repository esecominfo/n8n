import { supabase } from './supabase';

export type Unit = 'count' | 'ratio' | 'seconds' | 'usd';

export interface KpiRow {
  key: string;
  name: string;
  unit: Unit;
  stage: string;
  summable: boolean;
  platform: string | null;
  current: number | null;
  previous: number | null;
  change: number | null;
  periodFrom: string;
  periodTo: string;
}

export interface Kpi {
  key: string;
  label: string;
  unit: Unit;
  current: number | null;
  previous: number | null;
  change: number | null;
  byPlatform: { platform: string; current: number | null }[];
  note: string | null;
}

// Vietnamese labels and the order the tiles appear in (funnel order).
export const KPI_ORDER: { key: string; label: string }[] = [
  { key: 'qualified_leads', label: 'Lead đủ điều kiện' },
  { key: 'booking_conversion', label: 'Tỷ lệ đặt lịch' },
  { key: 'revenue', label: 'Doanh thu' },
  { key: 'cost_per_booking', label: 'Chi phí mỗi lịch hẹn' },
  { key: 'marketing_roi', label: 'ROI marketing' },
  { key: 'organic_reach', label: 'Reach tự nhiên' },
  { key: 'engagement_rate', label: 'Tỷ lệ tương tác' },
  { key: 'video_retention', label: 'Giữ chân video' },
  { key: 'follower_growth', label: 'Follower mới' },
  { key: 'content_output', label: 'Bài đã đăng' },
];

function num(v: unknown): number | null {
  if (typeof v === 'number') return v;
  if (typeof v === 'string' && v.trim() !== '' && !Number.isNaN(Number(v))) return Number(v);
  return null;
}
function str(v: unknown): string {
  return typeof v === 'string' ? v : '';
}
function unit(v: unknown): Unit {
  return v === 'ratio' || v === 'seconds' || v === 'usd' ? v : 'count';
}

export async function loadKpiRows(days = 7): Promise<KpiRow[]> {
  const { data, error } = await supabase.schema('core').rpc('dashboard_kpis', { p_days: days });
  if (error) throw new Error(error.message);
  const rows: unknown[] = Array.isArray(data) ? data : [];
  const out: KpiRow[] = [];
  for (const raw of rows) {
    if (typeof raw !== 'object' || raw === null) continue;
    const r: Record<string, unknown> = Object.fromEntries(Object.entries(raw));
    out.push({
      key: str(r.metric_key),
      name: str(r.name),
      unit: unit(r.unit),
      stage: str(r.funnel_stage),
      summable: r.sum_across_platforms === true,
      platform: typeof r.platform === 'string' ? r.platform : null,
      current: num(r.current_value),
      previous: num(r.previous_value),
      change: num(r.change_ratio),
      periodFrom: str(r.period_from),
      periodTo: str(r.period_to),
    });
  }
  return out;
}

/** One tile per metric. Per-platform rows are summed only when that is meaningful. */
export function toKpis(rows: KpiRow[]): Kpi[] {
  return KPI_ORDER.map(({ key, label }) => {
    const def = rows.find((r) => r.key === key);
    const u = def?.unit ?? 'count';
    const summable = def?.summable ?? true;
    const mine = rows.filter((r) => r.key === key && r.platform !== null);
    const all = mine.find((r) => r.platform === 'all');
    const perPlatform = mine.filter((r) => r.platform !== 'all');
    const empty: Kpi = { key, label, unit: u, current: null, previous: null, change: null, byPlatform: [], note: null };

    if (all) return { ...empty, current: all.current, previous: all.previous, change: all.change };
    if (perPlatform.length === 0) return empty;

    const byPlatform = perPlatform.map((r) => ({ platform: r.platform ?? '', current: r.current }));
    if (!summable) return { ...empty, byPlatform, note: 'Mỗi nền tảng đo khác nhau, không cộng gộp' };

    const sum = (pick: (r: KpiRow) => number | null) => {
      const vals = perPlatform.map(pick).filter((v): v is number => v !== null);
      return vals.length ? vals.reduce((a, b) => a + b, 0) : null;
    };
    const current = sum((r) => r.current);
    const previous = sum((r) => r.previous);
    const change = current !== null && previous ? (current - previous) / previous : null;
    return { ...empty, current, previous, change, byPlatform };
  });
}

export function formatValue(v: number | null, u: Unit): string {
  if (v === null) return '— chưa có dữ liệu';
  if (u === 'ratio') return `${(v * 100).toFixed(1)}%`;
  if (u === 'usd') return `$${Math.round(v).toLocaleString('en-US')}`;
  if (u === 'seconds') return `${v.toFixed(1)} giây`;
  return Math.round(v).toLocaleString('en-US');
}

export function formatChange(change: number | null): string | null {
  if (change === null || !Number.isFinite(change)) return null;
  const pct = Math.round(change * 100);
  return `${pct > 0 ? '+' : ''}${pct}% so với kỳ trước`;
}
