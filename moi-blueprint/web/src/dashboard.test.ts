import { describe, expect, it } from 'vitest';
import { formatChange, formatValue, toKpis, type KpiRow } from './dashboard';

const row = (p: Partial<KpiRow>): KpiRow => ({
  key: 'revenue',
  name: '',
  unit: 'usd',
  stage: '',
  summable: true,
  platform: null,
  current: null,
  previous: null,
  change: null,
  periodFrom: '2026-12-17',
  periodTo: '2026-12-23',
  ...p,
});

describe('toKpis', () => {
  it('shows no data for metrics without rows (never 0)', () => {
    const k = toKpis([row({})]).find((x) => x.key === 'revenue');
    expect(k?.current).toBeNull();
    expect(formatValue(k?.current ?? null, 'usd')).toBe('— chưa có dữ liệu');
  });

  it('uses the all-platform row when present', () => {
    const k = toKpis([row({ platform: 'all', current: 1200, previous: 1000, change: 0.2 })]).find(
      (x) => x.key === 'revenue',
    );
    expect(k?.current).toBe(1200);
    expect(formatChange(k?.change ?? null)).toBe('+20% so với kỳ trước');
  });

  it('sums summable metrics across platforms', () => {
    const rows = [
      row({ key: 'follower_growth', unit: 'count', platform: 'instagram', current: 30, previous: 20 }),
      row({ key: 'follower_growth', unit: 'count', platform: 'tiktok', current: 10, previous: 20 }),
    ];
    const k = toKpis(rows).find((x) => x.key === 'follower_growth');
    expect(k?.current).toBe(40);
    expect(k?.change).toBe(0);
  });

  it('does not sum metrics that differ by platform', () => {
    const rows = [
      row({ key: 'organic_reach', unit: 'count', summable: false, platform: 'instagram', current: 500 }),
      row({ key: 'organic_reach', unit: 'count', summable: false, platform: 'facebook', current: 300 }),
    ];
    const k = toKpis(rows).find((x) => x.key === 'organic_reach');
    expect(k?.current).toBeNull();
    expect(k?.byPlatform).toHaveLength(2);
  });
});

describe('format', () => {
  it('formats units', () => {
    expect(formatValue(0.1234, 'ratio')).toBe('12.3%');
    expect(formatValue(1534.6, 'usd')).toBe('$1,535');
    expect(formatValue(0, 'count')).toBe('0');
    expect(formatChange(null)).toBeNull();
    expect(formatChange(-0.05)).toBe('-5% so với kỳ trước');
  });
});
