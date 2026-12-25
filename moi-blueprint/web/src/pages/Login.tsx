import { useState, type FormEvent } from 'react';
import { useAuth } from '../auth';

export function Login() {
  const { signIn } = useAuth();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setMessage(null);
    const err = await signIn(email.trim(), password);
    if (err) setMessage(err === 'Invalid login credentials' ? 'Sai email hoặc mật khẩu.' : err);
    setBusy(false);
  }

  return (
    <div className="center">
      <form className="card login" onSubmit={onSubmit}>
        <h1>MOI Marketing Intelligence</h1>
        <label>
          Email
          <input type="email" autoComplete="username" value={email} onChange={(e) => setEmail(e.target.value)} required />
        </label>
        <label>
          Mật khẩu
          <input
            type="password"
            autoComplete="current-password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            required
          />
        </label>
        {message && <p className="error">{message}</p>}
        <button type="submit" disabled={busy}>
          {busy ? 'Đang đăng nhập…' : 'Đăng nhập'}
        </button>
      </form>
    </div>
  );
}
