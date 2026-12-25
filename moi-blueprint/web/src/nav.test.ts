import { describe, expect, it } from 'vitest';
import { PAGES, homeFor, isRole, menuFor } from './nav';

const titles = (roles: Parameters<typeof menuFor>[0]) => menuFor(roles).map((p) => p.title);

describe('menu by role', () => {
  it('owner sees every page', () => {
    expect(titles(['owner'])).toEqual(PAGES.map((p) => p.title));
  });

  it('medical reviewer sees only the approval page', () => {
    expect(titles(['medical_reviewer'])).toEqual(['Duyệt bài']);
  });

  it('creator sees calendar and approval, not dashboard, funnel or settings', () => {
    expect(titles(['creator'])).toEqual(['Lịch nội dung', 'Duyệt bài']);
  });

  it('several roles combine', () => {
    expect(titles(['creator', 'medical_reviewer'])).toEqual(['Lịch nội dung', 'Duyệt bài']);
  });

  it('guest and no role see nothing', () => {
    expect(titles(['guest'])).toEqual([]);
    expect(titles([])).toEqual([]);
  });
});

describe('landing page', () => {
  it('lands on the first live page', () => {
    expect(homeFor(['owner'], 1)).toBe('/tong-quan');
    expect(homeFor(['medical_reviewer'], 1)).toBe('/duyet-bai');
    expect(homeFor(['creator'], 1)).toBe('/lich-noi-dung');
  });

  it('has no landing page when nothing is allowed', () => {
    expect(homeFor(['guest'], 1)).toBeNull();
  });
});

describe('isRole', () => {
  it('accepts known roles only', () => {
    expect(isRole('manager')).toBe(true);
    expect(isRole('admin')).toBe(false);
    expect(isRole(null)).toBe(false);
  });
});
