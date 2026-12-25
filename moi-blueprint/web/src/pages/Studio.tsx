import { useEffect, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { useAuth } from '../auth';
import {
  emptyItem,
  emptyVersion,
  GOAL_LABEL,
  GOALS,
  isGoal,
  isLanguage,
  isPlatform,
  LANGUAGES,
  listCampaigns,
  loadItem,
  PLATFORM_LABEL,
  PLATFORMS,
  saveItem,
  STATUS_LABEL,
  trackedUrl,
  type Campaign,
  type ItemDraft,
  type VersionDraft,
} from '../content';
import { listReview } from '../review';
import { fromCaInput, toCaInput } from '../time';

const LANGUAGE_LABEL = { en: 'English', es: 'Español', vi: 'Tiếng Việt' } as const;
const LOCKED = ['approved', 'scheduled', 'published'];

export function Studio() {
  const { id } = useParams();
  const isNew = !id || id === 'new';
  const navigate = useNavigate();
  const { session, membership } = useAuth();

  const [item, setItem] = useState<ItemDraft>(emptyItem);
  const [versions, setVersions] = useState<VersionDraft[]>([emptyVersion('instagram')]);
  const [removed, setRemoved] = useState<string[]>([]);
  const [campaigns, setCampaigns] = useState<Campaign[]>([]);
  const [loading, setLoading] = useState(!isNew);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<string | null>(null);
  const [reasons, setReasons] = useState<Record<string, string[]>>({});

  useEffect(() => {
    listCampaigns().then(setCampaigns).catch(() => setCampaigns([]));
  }, []);

  useEffect(() => {
    if (isNew) {
      setItem(emptyItem());
      setVersions([emptyVersion('instagram')]);
      setRemoved([]);
      setLoading(false);
      return;
    }
    setLoading(true);
    loadItem(id)
      .then(({ item: it, versions: vs }) => {
        setItem(it);
        setVersions(vs.length ? vs : [emptyVersion('instagram')]);
        setRemoved([]);
        return listReview(['rejected'], id);
      })
      .then((rows) => {
        const map: Record<string, string[]> = {};
        for (const r of rows) {
          map[r.versionId] = [
            r.marketingReason && `Marketing: ${r.marketingReason}`,
            r.medicalReason && `Y khoa: ${r.medicalReason}`,
          ].filter((x): x is string => !!x);
        }
        setReasons(map);
      })
      .catch((e: unknown) => setError(e instanceof Error ? e.message : String(e)))
      .finally(() => setLoading(false));
  }, [id, isNew]);

  const campaign = campaigns.find((c) => c.id === item.campaignId) ?? null;
  const setV = (i: number, patch: Partial<VersionDraft>) =>
    setVersions((vs) => vs.map((v, j) => (j === i ? { ...v, ...patch } : v)));

  function removeVersion(i: number) {
    const removedId = versions[i].id;
    if (removedId) setRemoved((r) => [...r, removedId]);
    setVersions((vs) => vs.filter((_, j) => j !== i));
  }

  async function save(submit: boolean) {
    if (!session || !membership) return;
    if (!item.title.trim()) {
      setError('Cần có tiêu đề bài.');
      return;
    }
    if (versions.length === 0) {
      setError('Cần ít nhất một phiên bản cho một kênh.');
      return;
    }
    setBusy(true);
    setError(null);
    setSaved(null);
    try {
      const savedId = await saveItem({
        tenantId: membership.tenantId,
        userId: session.user.id,
        item,
        versions,
        removedVersionIds: removed,
        submit,
      });
      setSaved(submit ? 'Đã gửi duyệt.' : 'Đã lưu.');
      if (isNew) navigate(`/studio/${savedId}`, { replace: true });
      else {
        const fresh = await loadItem(savedId);
        setItem(fresh.item);
        setVersions(fresh.versions);
        setRemoved([]);
      }
    } catch (e) {
      setError(friendly(e instanceof Error ? e.message : String(e)));
    } finally {
      setBusy(false);
    }
  }

  if (loading) return <p className="muted">Đang tải…</p>;

  return (
    <section className="studio">
      <header className="page-head">
        <h1>{isNew ? 'Bài mới' : `${item.code} · ${item.title || 'Chưa có tiêu đề'}`}</h1>
        <span className="tz">{!isNew && (STATUS_LABEL[item.status] ?? item.status)} · Giờ California</span>
      </header>

      <div className="card form-grid">
        <label className="wide">
          Tiêu đề bài
          <input value={item.title} onChange={(e) => setItem({ ...item, title: e.target.value })} required />
        </label>
        <label>
          Mục tiêu
          <select value={item.goal} onChange={(e) => setItem({ ...item, goal: isGoal(e.target.value) ? e.target.value : '' })}>
            <option value="">—</option>
            {GOALS.map((g) => (
              <option key={g} value={g}>
                {GOAL_LABEL[g]}
              </option>
            ))}
          </select>
        </label>
        <label>
          Chiến dịch
          <select value={item.campaignId} onChange={(e) => setItem({ ...item, campaignId: e.target.value })}>
            <option value="">— không thuộc chiến dịch</option>
            {campaigns.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </label>
        <label className="wide">
          Thông điệp chính
          <input value={item.keyMessage} onChange={(e) => setItem({ ...item, keyMessage: e.target.value })} />
        </label>
        <label>
          Kêu gọi hành động (CTA)
          <input value={item.cta} onChange={(e) => setItem({ ...item, cta: e.target.value })} placeholder="Đặt lịch tư vấn" />
        </label>
        <label>
          Hạn hoàn thành
          <input type="date" value={item.dueOn} onChange={(e) => setItem({ ...item, dueOn: e.target.value })} />
        </label>
        <label className="check wide">
          <input
            type="checkbox"
            checked={item.requiresMedicalReview}
            onChange={(e) => setItem({ ...item, requiresMedicalReview: e.target.checked })}
          />
          Cần người duyệt y khoa (nói về kết quả, an toàn, thủ thuật hoặc ảnh trước–sau)
        </label>
      </div>

      <h2>Phiên bản theo kênh</h2>
      {versions.map((v, i) => {
        const locked = LOCKED.includes(v.status);
        const preview = trackedUrl(v, v.trackingCode, v.utmCampaign ?? campaign?.utmCampaign ?? null);
        return (
          <div key={v.id ?? `new-${i}`} className="card form-grid version">
            <div className="version-head wide">
              <strong>{v.trackingCode ?? 'Mã theo dõi sinh khi lưu'}</strong>
              <span className="chip">{STATUS_LABEL[v.status] ?? v.status}</span>
              <button className="link push" onClick={() => removeVersion(i)} disabled={busy}>
                Bỏ phiên bản này
              </button>
            </div>
            <label>
              Kênh
              <select
                value={v.platform}
                disabled={!!v.id}
                onChange={(e) => isPlatform(e.target.value) && setV(i, { platform: e.target.value })}
              >
                {PLATFORMS.map((p) => (
                  <option key={p} value={p}>
                    {PLATFORM_LABEL[p]}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Ngôn ngữ
              <select
                value={v.language}
                disabled={!!v.id}
                onChange={(e) => isLanguage(e.target.value) && setV(i, { language: e.target.value })}
              >
                {LANGUAGES.map((l) => (
                  <option key={l} value={l}>
                    {LANGUAGE_LABEL[l]}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Giờ đăng dự kiến (California)
              <input
                type="datetime-local"
                value={toCaInput(v.plannedAt)}
                onChange={(e) => setV(i, { plannedAt: fromCaInput(e.target.value) })}
              />
            </label>
            <label>
              Bản A/B
              <input value={v.label} disabled={!!v.id} maxLength={2} onChange={(e) => setV(i, { label: e.target.value })} />
            </label>
            <label className="wide">
              Caption
              <textarea rows={5} value={v.caption} onChange={(e) => setV(i, { caption: e.target.value })} />
            </label>
            <label className="wide">
              Hashtag (cách nhau bằng dấu cách)
              <input value={v.hashtags} onChange={(e) => setV(i, { hashtags: e.target.value })} />
            </label>
            <label>
              Link đích
              <input
                type="url"
                value={v.destinationUrl}
                placeholder="https://…"
                onChange={(e) => setV(i, { destinationUrl: e.target.value })}
              />
            </label>
            <label>
              Loại
              <select value={v.utmMedium} onChange={(e) => setV(i, { utmMedium: e.target.value === 'paid' ? 'paid' : 'organic' })}>
                <option value="organic">Tự nhiên</option>
                <option value="paid">Quảng cáo</option>
              </select>
            </label>
            <div className="wide muted utm">
              Link UTM: {preview ?? (v.destinationUrl ? 'sinh sau khi lưu' : '— thêm link đích để có link UTM')}
            </div>
            {v.status === 'rejected' && v.id && (reasons[v.id]?.length ?? 0) > 0 && (
              <div className="wide warn">
                Bị trả lại — {reasons[v.id].join(' · ')}. Sửa xong bấm “Gửi duyệt” để duyệt lại.
              </div>
            )}
            {locked && (
              <div className="wide warn">Bài này đã duyệt. Sửa caption hoặc hashtag sẽ đưa bài về trạng thái chờ duyệt lại.</div>
            )}
          </div>
        );
      })}

      <div className="toolbar">
        <button className="ghost" onClick={() => setVersions((vs) => [...vs, emptyVersion('facebook')])} disabled={busy}>
          + Thêm kênh
        </button>
      </div>

      {error && <p className="error">{error}</p>}
      {saved && <p className="ok">{saved}</p>}

      <div className="toolbar sticky">
        <button className="ghost" onClick={() => navigate('/lich-noi-dung')} disabled={busy}>
          Về lịch
        </button>
        <button className="ghost push" onClick={() => void save(false)} disabled={busy}>
          {busy ? 'Đang lưu…' : 'Lưu nháp'}
        </button>
        <button onClick={() => void save(true)} disabled={busy}>
          Gửi duyệt
        </button>
      </div>
    </section>
  );
}

function friendly(message: string): string {
  if (message.includes('row-level security')) return 'Tài khoản này không có quyền sửa bài này.';
  if (message.includes('duplicate key') && message.includes('content_item_id'))
    return 'Đã có phiên bản cùng kênh, ngôn ngữ và bản A/B. Đổi bản A/B (ví dụ B) nếu muốn thêm.';
  return message;
}
