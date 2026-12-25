import type { Session } from '@supabase/supabase-js';
import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from 'react';
import { TENANT_SLUG } from './config';
import { isRole, type Role } from './nav';
import { supabase } from './supabase';

interface Membership {
  tenantId: string;
  roles: Role[];
  displayName: string | null;
}

interface AuthState {
  loading: boolean;
  session: Session | null;
  membership: Membership | null;
  error: string | null;
  signIn: (email: string, password: string) => Promise<string | null>;
  signOut: () => Promise<void>;
}

const AuthContext = createContext<AuthState | null>(null);

async function loadMembership(userId: string): Promise<Membership> {
  const core = supabase.schema('core');
  const tenant = await core.from('tenants').select('id').eq('slug', TENANT_SLUG).maybeSingle();
  if (tenant.error) throw new Error(tenant.error.message);
  if (!tenant.data) return { tenantId: '', roles: [], displayName: null };

  const rows = await core
    .from('memberships')
    .select('role, display_name')
    .eq('tenant_id', tenant.data.id)
    .eq('user_id', userId);
  if (rows.error) throw new Error(rows.error.message);

  const roles: Role[] = [];
  let displayName: string | null = null;
  for (const row of rows.data ?? []) {
    if (isRole(row.role)) roles.push(row.role);
    if (!displayName && typeof row.display_name === 'string') displayName = row.display_name;
  }
  return { tenantId: tenant.data.id, roles, displayName };
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [loading, setLoading] = useState(true);
  const [session, setSession] = useState<Session | null>(null);
  const [membership, setMembership] = useState<Membership | null>(null);
  const [error, setError] = useState<string | null>(null);

  const refresh = useCallback(async (next: Session | null) => {
    setSession(next);
    setError(null);
    if (!next) {
      setMembership(null);
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      setMembership(await loadMembership(next.user.id));
    } catch (e) {
      setMembership(null);
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void supabase.auth.getSession().then(({ data }) => refresh(data.session));
    const { data } = supabase.auth.onAuthStateChange((event, next) => {
      if (event === 'SIGNED_IN' || event === 'SIGNED_OUT' || event === 'USER_UPDATED') {
        // Defer so the Supabase client finishes its own state change first.
        setTimeout(() => void refresh(next), 0);
      }
    });
    return () => data.subscription.unsubscribe();
  }, [refresh]);

  const signIn = useCallback(async (email: string, password: string) => {
    const { error: e } = await supabase.auth.signInWithPassword({ email, password });
    return e ? e.message : null;
  }, []);

  const signOut = useCallback(async () => {
    await supabase.auth.signOut();
  }, []);

  return (
    <AuthContext.Provider value={{ loading, session, membership, error, signIn, signOut }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
}
