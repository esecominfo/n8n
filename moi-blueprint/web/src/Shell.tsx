import { NavLink, Outlet } from 'react-router-dom';
import { useAuth } from './auth';
import { CURRENT_PHASE } from './config';
import { ROLE_LABEL, isLive, menuFor } from './nav';

export function Shell() {
  const { session, membership, signOut } = useAuth();
  const roles = membership?.roles ?? [];
  const name = membership?.displayName ?? session?.user.email ?? '';

  return (
    <div className="shell">
      <aside className="side">
        <div className="brand">MOI · Marketing</div>
        <nav>
          {menuFor(roles).map((page) =>
            isLive(page, CURRENT_PHASE) ? (
              <NavLink key={page.path} to={page.path} className="nav-item">
                {page.title}
              </NavLink>
            ) : (
              <span key={page.path} className="nav-item off" title={`Mở ở Phase ${page.phase}`}>
                {page.title} <small>Phase {page.phase}</small>
              </span>
            ),
          )}
        </nav>
        <div className="me">
          <div>{name}</div>
          <div className="muted">{roles.map((r) => ROLE_LABEL[r]).join(', ')}</div>
          <button className="link" onClick={() => void signOut()}>
            Đăng xuất
          </button>
        </div>
      </aside>
      <main className="main">
        <Outlet />
      </main>
    </div>
  );
}
