import type { ReactNode } from 'react';
import { Navigate, Route, Routes } from 'react-router-dom';
import { useAuth } from './auth';
import { CURRENT_PHASE } from './config';
import { canSee, canUseStudio, homeFor, isLive, PAGES } from './nav';
import { Calendar } from './pages/Calendar';
import { Overview } from './pages/Overview';
import { Review } from './pages/Review';
import { Studio } from './pages/Studio';
import { Login } from './pages/Login';
import { Placeholder } from './pages/Placeholder';
import { Shell } from './Shell';

function Message({ title, body, action }: { title: string; body: string; action?: ReactNode }) {
  return (
    <div className="center">
      <div className="card login">
        <h1>{title}</h1>
        <p>{body}</p>
        {action}
      </div>
    </div>
  );
}

const PAGE_VIEWS: Record<string, ReactNode> = {
  '/tong-quan': <Overview />,
  '/lich-noi-dung': <Calendar />,
  '/duyet-bai': <Review />,
};

export function App() {
  const { loading, session, membership, error, signOut } = useAuth();

  if (loading) return <Message title="Đang tải…" body="" />;
  if (!session) return <Login />;

  const logout = (
    <button className="link" onClick={() => void signOut()}>
      Đăng xuất
    </button>
  );
  if (error) return <Message title="Không đọc được quyền" body={error} action={logout} />;

  const roles = membership?.roles ?? [];
  const home = homeFor(roles, CURRENT_PHASE);
  if (!home) {
    return (
      <Message
        title="Chưa được cấp vai trò"
        body="Tài khoản này đăng nhập được nhưng chưa có vai trò trong MOI. Nhờ chủ spa cấp quyền."
        action={logout}
      />
    );
  }

  return (
    <Routes>
      <Route element={<Shell />}>
        {PAGES.filter((p) => canSee(roles, p) && isLive(p, CURRENT_PHASE)).map((p) => (
          <Route
            key={p.path}
            path={p.path}
            element={PAGE_VIEWS[p.path] ?? <Placeholder page={p} />}
          />
        ))}
        {canUseStudio(roles) && <Route path="/studio/:id" element={<Studio />} />}
        <Route path="*" element={<Navigate to={home} replace />} />
      </Route>
    </Routes>
  );
}
