import type { PageDef } from '../nav';

export function Placeholder({ page }: { page: PageDef }) {
  return (
    <section>
      <header className="page-head">
        <h1>{page.title}</h1>
        <span className="tz">Giờ {page.timeZone}</span>
      </header>
      <p className="question">{page.question}</p>
      <div className="card empty">
        <p>— chưa có dữ liệu</p>
        <p className="muted">Trang này được dựng ở sprint {page.sprint}.</p>
      </div>
    </section>
  );
}
