import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useAuth } from '../auth';
import {
  listCalendar,
  listOpenItems,
  PLATFORM_LABEL,
  STATUS_LABEL,
  type CalendarEntry,
  type ItemSummary,
} from '../content';
import { canUseStudio } from '../nav';
import { addDays, caDay, caDayStart, caTime, mondayOf, todayCa } from '../time';

const WEEKDAYS = ['Thứ 2', 'Thứ 3', 'Thứ 4', 'Thứ 5', 'Thứ 6', 'Thứ 7', 'Chủ nhật'];

export function Calendar() {
  const { membership } = useAuth();
  const navigate = useNavigate();
  const [monday, setMonday] = useState(() => mondayOf(todayCa()));
  const [entries, setEntries] = useState<CalendarEntry[]>([]);
  const [open, setOpen] = useState<ItemSummary[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [updatedAt, setUpdatedAt] = useState<string>('');

  const days = useMemo(() => Array.from({ length: 7 }, (_, i) => addDays(monday, i)), [monday]);
  const studio = canUseStudio(membership?.roles ?? []);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    Promise.all([listCalendar(caDayStart(monday), caDayStart(addDays(monday, 7))), listOpenItems()])
      .then(([cal, items]) => {
        if (cancelled) return;
        setEntries(cal);
        setOpen(items);
        setUpdatedAt(caTime(new Date().toISOString()));
      })
      .catch((e: unknown) => !cancelled && setError(e instanceof Error ? e.message : String(e)))
      .finally(() => !cancelled && setLoading(false));
    return () => {
      cancelled = true;
    };
  }, [monday]);

  const byDay = useMemo(() => {
    const map = new Map<string, CalendarEntry[]>();
    for (const e of entries) {
      const d = caDay(e.slotAt);
      map.set(d, [...(map.get(d) ?? []), e]);
    }
    return map;
  }, [entries]);

  const today = todayCa();
  const fmt = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}`;

  return (
    <section>
      <header className="page-head">
        <h1>Lịch nội dung</h1>
        <span className="tz">Giờ California{updatedAt && ` · cập nhật lúc ${updatedAt}`}</span>
      </header>
      <p className="question">Tuần này đăng gì, ở kênh nào, đã sẵn sàng chưa?</p>

      <div className="toolbar">
        <button className="ghost" onClick={() => setMonday(addDays(monday, -7))}>
          ← Tuần trước
        </button>
        <button className="ghost" onClick={() => setMonday(mondayOf(todayCa()))}>
          Tuần này
        </button>
        <button className="ghost" onClick={() => setMonday(addDays(monday, 7))}>
          Tuần sau →
        </button>
        <strong className="range">
          {fmt(days[0])} – {fmt(days[6])}/{days[6].slice(0, 4)}
        </strong>
        {studio && (
          <button className="push" onClick={() => navigate('/studio/new')}>
            + Tạo bài
          </button>
        )}
      </div>

      {error && <p className="error">{error}</p>}

      <div className="week">
        {days.map((d, i) => (
          <div key={d} className={`day${d === today ? ' today' : ''}`}>
            <div className="day-head">
              {WEEKDAYS[i]} <span className="muted">{fmt(d)}</span>
            </div>
            {(byDay.get(d) ?? []).map((e) => (
              <Link key={e.versionId} to={`/studio/${e.itemId}`} className={`entry st-${e.publicationStatus ?? e.versionStatus}`}>
                <div className="entry-top">
                  <span>{caTime(e.slotAt)}</span>
                  <span className="chip">{PLATFORM_LABEL[e.platform]}</span>
                </div>
                <div className="entry-title">{e.title}</div>
                <div className="muted">
                  {e.trackingCode} · {STATUS_LABEL[e.publicationStatus ?? e.versionStatus] ?? e.versionStatus}
                  {e.requiresMedicalReview && ' · cần duyệt y khoa'}
                </div>
              </Link>
            ))}
            {!loading && !(byDay.get(d) ?? []).length && <div className="muted empty-day">—</div>}
          </div>
        ))}
      </div>

      <h2>Bài đang làm</h2>
      {!loading && open.length === 0 && <p className="muted">— chưa có bài nào</p>}
      <ul className="open-list">
        {open.map((it) => (
          <li key={it.id}>
            <Link to={`/studio/${it.id}`}>
              <span className="code">{it.code}</span> {it.title}
            </Link>
            <span className="chip">{STATUS_LABEL[it.status] ?? it.status}</span>
          </li>
        ))}
      </ul>
    </section>
  );
}
