import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { listCalendar, PLATFORM_LABEL, type CalendarEntry } from '../content';
import { formatChange, formatValue, loadKpiRows, toKpis, type Kpi } from '../dashboard';
import { listReview, waitingOn, type ReviewItem } from '../review';
import { addDays, caDayStart, caTime, todayCa, toCaInput } from '../time';

interface Todo {
  key: string;
  text: string;
  detail: string;
  to: string;
  level: 'danger' | 'warn';
}

const READY = ['approved', 'scheduled', 'published'];

function when(iso: string): string {
  const v = toCaInput(iso);
  return `${v.slice(8, 10)}/${v.slice(5, 7)} ${v.slice(11, 16)}`;
}

/** Work that needs someone now: overdue or soon-due posts not yet approved, sent-back posts, waiting reviews. */
export function buildTodos(upcoming: CalendarEntry[], waiting: ReviewItem[], rejected: ReviewItem[], nowIso: string): Todo[] {
  const todos: Todo[] = [];
  const soon = new Date(new Date(nowIso).getTime() + 48 * 3600 * 1000).toISOString();
  for (const e of upcoming) {
    const state = e.publicationStatus ?? e.versionStatus;
    if (state === 'failed') {
      todos.push({ key: `f-${e.versionId}`, text: `${e.trackingCode} đăng lỗi`, detail: e.title, to: `/studio/${e.itemId}`, level: 'danger' });
    } else if (!READY.includes(state) && e.slotAt < nowIso) {
      todos.push({ key: `o-${e.versionId}`, text: `${e.trackingCode} đã quá giờ đăng (${when(e.slotAt)}) mà chưa duyệt`, detail: e.title, to: '/duyet-bai', level: 'danger' });
    } else if (!READY.includes(state) && e.slotAt < soon) {
      todos.push({ key: `s-${e.versionId}`, text: `${e.trackingCode} đăng lúc ${when(e.slotAt)} nhưng chưa duyệt`, detail: e.title, to: '/duyet-bai', level: 'warn' });
    }
  }
  for (const r of rejected) {
    todos.push({ key: `r-${r.versionId}`, text: `${r.trackingCode} bị trả lại`, detail: [r.marketingReason, r.medicalReason].filter(Boolean).join(' · ') || r.title, to: `/studio/${r.itemId}`, level: 'warn' });
  }
  const flagged = new Set(todos.map((t) => t.key.slice(2)));
  const rest = waiting.filter((w) => !flagged.has(w.versionId));
  if (rest.length > 0) {
    const medical = rest.filter((w) => waitingOn(w).includes('duyệt y khoa')).length;
    todos.push({
      key: 'waiting',
      text: `${rest.length} bài khác đang chờ duyệt`,
      detail: medical ? `${medical} bài cần duyệt y khoa` : 'chỉ cần duyệt marketing',
      to: '/duyet-bai',
      level: 'warn',
    });
  }
  return todos;
}

export function Overview() {
  const [kpis, setKpis] = useState<Kpi[]>([]);
  const [period, setPeriod] = useState<{ from: string; to: string } | null>(null);
  const [todos, setTodos] = useState<Todo[]>([]);
  const [week, setWeek] = useState<CalendarEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [updatedAt, setUpdatedAt] = useState('');

  useEffect(() => {
    const now = new Date().toISOString();
    const today = todayCa();
    Promise.all([
      loadKpiRows(7),
      listCalendar(caDayStart(addDays(today, -7)), caDayStart(addDays(today, 8))),
      listReview(['review']),
      listReview(['rejected']),
    ])
      .then(([rows, cal, waiting, rejected]) => {
        setKpis(toKpis(rows));
        if (rows[0]) setPeriod({ from: rows[0].periodFrom, to: rows[0].periodTo });
        setTodos(buildTodos(cal, waiting, rejected, now));
        setWeek(cal.filter((e) => e.slotAt >= now).slice(0, 8));
        setUpdatedAt(caTime(now));
      })
      .catch((e: unknown) => setError(e instanceof Error ? e.message : String(e)))
      .finally(() => setLoading(false));
  }, []);

  const fmt = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}`;
  const hasData = kpis.some((k) => k.current !== null || k.byPlatform.length > 0);

  return (
    <section>
      <header className="page-head">
        <h1>Tổng quan</h1>
        <span className="tz">Giờ California{updatedAt && ` · cập nhật lúc ${updatedAt}`}</span>
      </header>
      <p className="question">Marketing tuần này có đang mang về khách không?</p>
      {error && <p className="error">{error}</p>}

      <h2>Việc cần làm</h2>
      {!loading && todos.length === 0 && <p className="muted">Không có việc gấp. Không bài nào quá hạn, bị trả lại hay đang chờ duyệt.</p>}
      <ul className="todos">
        {todos.map((t) => (
          <li key={t.key} className={`todo lvl-${t.level}`}>
            <Link to={t.to}>
              <strong>{t.text}</strong>
              <span className="muted">{t.detail}</span>
            </Link>
          </li>
        ))}
      </ul>

      <h2>
        Số liệu 7 ngày {period && <span className="muted">({fmt(period.from)} – {fmt(period.to)}, so với 7 ngày trước đó)</span>}
      </h2>
      {!loading && !hasData && (
        <p className="muted">
          Chưa có số liệu: số sẽ về khi các workflow SYNC kết nối Instagram, Facebook, YouTube, GA4 và GHL. Ô trống ghi “— chưa có dữ liệu”, không ghi 0.
        </p>
      )}
      <div className="kpis">
        {kpis.map((k) => (
          <div key={k.key} className="card kpi">
            <div className="muted">{k.label}</div>
            <div className={k.current === null && k.byPlatform.length === 0 ? 'kpi-value none' : 'kpi-value'}>
              {k.current !== null || k.byPlatform.length === 0 ? formatValue(k.current, k.unit) : 'Theo kênh'}
            </div>
            {formatChange(k.change) && <div className="muted">{formatChange(k.change)}</div>}
            {k.byPlatform.length > 0 && (
              <ul className="by-platform">
                {k.byPlatform.map((p) => (
                  <li key={p.platform}>
                    {p.platform} <span>{formatValue(p.current, k.unit)}</span>
                  </li>
                ))}
              </ul>
            )}
            {k.note && <div className="muted small">{k.note}</div>}
          </div>
        ))}
      </div>

      <h2>Sắp đăng</h2>
      {!loading && week.length === 0 && <p className="muted">— chưa có bài nào lên lịch trong 7 ngày tới</p>}
      <ul className="open-list">
        {week.map((e) => (
          <li key={e.versionId}>
            <Link to={`/studio/${e.itemId}`}>
              <span className="code">{when(e.slotAt)}</span> {e.title}
            </Link>
            <span className="chip">{PLATFORM_LABEL[e.platform]}</span>
          </li>
        ))}
      </ul>
    </section>
  );
}
