import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../auth';
import { PLATFORM_LABEL, STATUS_LABEL } from '../content';
import { canUseStudio } from '../nav';
import {
  decide,
  decisionsFor,
  friendlyDecisionError,
  listReview,
  waitingOn,
  type ApprovalType,
  type Decision,
  type ReviewItem,
} from '../review';
import { caTime, toCaInput } from '../time';

const TABS = {
  waiting: { label: 'Chờ duyệt', statuses: ['review'] },
  done: { label: 'Đã xử lý', statuses: ['approved', 'rejected', 'scheduled', 'published'] },
} as const;
type Tab = keyof typeof TABS;

const TYPE_LABEL: Record<ApprovalType, string> = { marketing: 'Marketing', medical: 'Y khoa' };
const DECISION_LABEL: Record<Decision, string> = { pending: 'Chưa duyệt', approved: 'Đã duyệt', rejected: 'Trả lại' };

function when(iso: string | null): string {
  if (!iso) return '— chưa có giờ đăng';
  const v = toCaInput(iso);
  return `${v.slice(8, 10)}/${v.slice(5, 7)} ${v.slice(11, 16)}`;
}

export function Review() {
  const { session, membership } = useAuth();
  const roles = membership?.roles ?? [];
  const [tab, setTab] = useState<Tab>('waiting');
  const [items, setItems] = useState<ReviewItem[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [updatedAt, setUpdatedAt] = useState('');

  const load = useCallback(async (keep?: string | null) => {
    setLoading(true);
    setError(null);
    try {
      const rows = await listReview([...TABS[tab].statuses]);
      setItems(rows);
      setSelected(keep && rows.some((r) => r.versionId === keep) ? keep : (rows[0]?.versionId ?? null));
      setUpdatedAt(caTime(new Date().toISOString()));
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  }, [tab]);

  useEffect(() => {
    void load();
  }, [load]);

  const current = items.find((i) => i.versionId === selected) ?? null;

  return (
    <section>
      <header className="page-head">
        <h1>Duyệt bài</h1>
        <span className="tz">Giờ California{updatedAt && ` · cập nhật lúc ${updatedAt}`}</span>
      </header>
      <p className="question">Bài nào đang chờ duyệt, và đã đủ điều kiện đăng chưa?</p>

      <div className="tabs">
        {(Object.keys(TABS) as Tab[]).map((t) => (
          <button key={t} className={t === tab ? 'tab on' : 'tab'} onClick={() => setTab(t)}>
            {TABS[t].label}
            {t === 'waiting' && tab === 'waiting' && !loading && ` (${items.length})`}
          </button>
        ))}
      </div>

      {error && <p className="error">{error}</p>}
      {!loading && items.length === 0 && (
        <p className="muted">{tab === 'waiting' ? '— không có bài nào chờ duyệt' : '— chưa có bài nào được xử lý'}</p>
      )}

      <div className="review">
        <ul className="review-list">
          {items.map((it) => (
            <li key={it.versionId}>
              <button className={`review-row${it.versionId === selected ? ' on' : ''}`} onClick={() => setSelected(it.versionId)}>
                <div className="entry-top">
                  <span className="code">{it.trackingCode}</span>
                  <span className="chip">{PLATFORM_LABEL[it.platform]}</span>
                </div>
                <div className="entry-title">{it.title}</div>
                <div className="muted">
                  {when(it.plannedAt)} ·{' '}
                  {it.status === 'review'
                    ? `chờ ${waitingOn(it).join(', ')}`
                    : (STATUS_LABEL[it.status] ?? it.status)}
                </div>
              </button>
            </li>
          ))}
        </ul>

        {current && (
          <Detail
            key={`${current.versionId}-${current.revision}-${current.status}`}
            item={current}
            allowed={decisionsFor(roles, current)}
            canEdit={canUseStudio(roles) && (roles.includes('owner') || roles.includes('manager') || current.ownerId === session?.user.id)}
            onDecided={() => void load(current.versionId)}
          />
        )}
      </div>
    </section>
  );
}

function Detail({
  item,
  allowed,
  canEdit,
  onDecided,
}: {
  item: ReviewItem;
  allowed: ApprovalType[];
  canEdit: boolean;
  onDecided: () => void;
}) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function act(type: ApprovalType, d: 'approved' | 'rejected') {
    if (d === 'rejected' && !reason.trim()) {
      setError('Ghi lý do trả lại để người làm bài biết cần sửa gì.');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await decide(item.versionId, type, d, d === 'rejected' ? reason : '');
      setReason('');
      onDecided();
    } catch (e) {
      setError(friendlyDecisionError(e instanceof Error ? e.message : String(e)));
    } finally {
      setBusy(false);
    }
  }

  const approvals: { type: ApprovalType; decision: Decision; reason: string | null }[] = [
    { type: 'marketing', decision: item.marketing, reason: item.marketingReason },
    ...(item.requiresMedicalReview
      ? [{ type: 'medical' as const, decision: item.medical, reason: item.medicalReason }]
      : []),
  ];

  return (
    <article className="card review-detail">
      <div className="version-head">
        <strong>
          {item.itemCode} · {item.title}
        </strong>
        <span className="chip">{STATUS_LABEL[item.status] ?? item.status}</span>
      </div>
      <div className="muted">
        {PLATFORM_LABEL[item.platform]} · {item.language.toUpperCase()} · {item.trackingCode} · bản sửa {item.revision} · đăng{' '}
        {when(item.plannedAt)}
      </div>

      {item.keyMessage && (
        <p>
          <span className="muted">Thông điệp:</span> {item.keyMessage}
        </p>
      )}
      <div className="caption">{item.caption || <span className="muted">— chưa có caption</span>}</div>
      {item.hashtags.length > 0 && <p className="muted">{item.hashtags.join(' ')}</p>}
      {item.cta && (
        <p>
          <span className="muted">CTA:</span> {item.cta}
        </p>
      )}
      <p className="muted utm">Link: {item.trackedUrl ?? '— chưa có link đích'}</p>

      {item.compliance && (
        <p className={item.compliance === 'block' ? 'error' : item.compliance === 'warn' ? 'warn' : 'ok'}>
          Kiểm tra tuân thủ (AI, chỉ để tham khảo):{' '}
          {item.compliance === 'pass' ? 'không thấy vấn đề' : item.compliance === 'warn' ? 'có điểm cần xem' : 'có lỗi nghiêm trọng'}
        </p>
      )}

      <table className="approvals">
        <tbody>
          {approvals.map((a) => (
            <tr key={a.type}>
              <td>{TYPE_LABEL[a.type]}</td>
              <td className={`d-${a.decision}`}>{DECISION_LABEL[a.decision]}</td>
              <td className="muted">{a.reason ?? ''}</td>
            </tr>
          ))}
        </tbody>
      </table>

      {allowed.length > 0 && (
        <div className="decide">
          <label>
            Lý do trả lại (bắt buộc khi trả lại)
            <textarea rows={3} value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Ví dụ: bỏ câu “hết hẳn sau 1 lần”" />
          </label>
          {allowed.map((type) => (
            <div key={type} className="toolbar">
              <span className="decide-label">{TYPE_LABEL[type]}:</span>
              <button onClick={() => void act(type, 'approved')} disabled={busy}>
                Duyệt
              </button>
              <button className="ghost danger" onClick={() => void act(type, 'rejected')} disabled={busy}>
                Trả lại
              </button>
            </div>
          ))}
          <p className="muted">Mỗi lần duyệt chỉ áp dụng cho bản sửa {item.revision}. Nếu caption bị sửa, bài phải duyệt lại.</p>
        </div>
      )}

      {error && <p className="error">{error}</p>}

      {canEdit && (
        <Link to={`/studio/${item.itemId}`} className="link-btn">
          {item.status === 'rejected' ? 'Sửa bài và gửi duyệt lại' : 'Mở trong Content Studio'}
        </Link>
      )}
    </article>
  );
}
