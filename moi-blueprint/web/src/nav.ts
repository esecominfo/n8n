// Which pages exist, who sees them, and in which phase they switch on.
// RLS in the database is the real guard; this only decides what the menu shows.

export const ROLES = ['owner', 'manager', 'medical_reviewer', 'creator', 'viewer', 'guest'] as const;
export type Role = (typeof ROLES)[number];

export function isRole(value: unknown): value is Role {
  return typeof value === 'string' && (ROLES as readonly string[]).includes(value);
}

export const ROLE_LABEL: Record<Role, string> = {
  owner: 'Chủ spa',
  manager: 'Quản lý marketing',
  medical_reviewer: 'Người duyệt y khoa',
  creator: 'Người làm nội dung',
  viewer: 'Người xem',
  guest: 'Khách',
};

export type TimeZoneLabel = 'California' | 'Việt Nam';

export interface PageDef {
  path: string;
  title: string;
  question: string;
  phase: number;
  sprint: string;
  roles: readonly Role[];
  timeZone: TimeZoneLabel;
}

export const PAGES: readonly PageDef[] = [
  {
    path: '/tong-quan',
    title: 'Tổng quan',
    question: 'Marketing tuần này có đang mang về khách không?',
    phase: 1,
    sprint: 'S3',
    roles: ['owner', 'manager', 'viewer'],
    timeZone: 'California',
  },
  {
    path: '/lich-noi-dung',
    title: 'Lịch nội dung',
    question: 'Tuần này đăng gì, ở kênh nào, đã sẵn sàng chưa?',
    phase: 1,
    sprint: 'S2',
    roles: ['owner', 'manager', 'creator'],
    timeZone: 'California',
  },
  {
    path: '/duyet-bai',
    title: 'Duyệt bài',
    question: 'Bài nào đang chờ duyệt, và đã đủ điều kiện đăng chưa?',
    phase: 1,
    sprint: 'S3',
    roles: ['owner', 'manager', 'medical_reviewer', 'creator'],
    timeZone: 'California',
  },
  {
    path: '/pheu-lead',
    title: 'Phễu lead',
    question: 'Lead đến từ đâu, và bao nhiêu người thành khách?',
    phase: 1.5,
    sprint: 'S4',
    roles: ['owner', 'manager'],
    timeZone: 'California',
  },
  {
    path: '/de-xuat-ai',
    title: 'Đề xuất AI',
    question: 'AI đề xuất làm gì tiếp, dựa trên bằng chứng nào?',
    phase: 1.5,
    sprint: 'S5',
    roles: ['owner', 'manager'],
    timeZone: 'Việt Nam',
  },
  {
    path: '/cai-dat',
    title: 'Cài đặt',
    question: 'Kết nối nền tảng nào đang chạy, ai có quyền gì?',
    phase: 1,
    sprint: 'S2',
    roles: ['owner'],
    timeZone: 'Việt Nam',
  },
];

export function canSee(roles: readonly Role[], page: PageDef): boolean {
  return page.roles.some((r) => roles.includes(r));
}

export function isLive(page: PageDef, currentPhase: number): boolean {
  return page.phase <= currentPhase;
}

/** Pages this person's roles allow, in menu order, whether live yet or not. */
export function menuFor(roles: readonly Role[]): PageDef[] {
  return PAGES.filter((p) => canSee(roles, p));
}

/** Where to land after login: the first live page the person may open. */
export function homeFor(roles: readonly Role[], currentPhase: number): string | null {
  const page = menuFor(roles).find((p) => isLive(p, currentPhase));
  return page ? page.path : null;
}

/** Roles that may create and edit posts in Content Studio. */
export const STUDIO_ROLES: readonly Role[] = ['owner', 'manager', 'creator'];

export function canUseStudio(roles: readonly Role[]): boolean {
  return STUDIO_ROLES.some((r) => roles.includes(r));
}
