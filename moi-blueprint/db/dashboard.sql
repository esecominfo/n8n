-- Sprint 3: data for the Tổng quan screen (migration moi_mi_10_dashboard).
-- Wraps metrics.kpi_summary so the web app reads it through the already exposed core schema.
-- Period: the last p_days full days in the tenant's time zone (California), vs the days before.
-- Every metric definition comes back, so a metric with no data shows "chưa có dữ liệu", not 0.

create or replace function core.dashboard_kpis(p_days integer default 7)
returns table (
  metric_key text, name text, unit text, funnel_stage text, sum_across_platforms boolean,
  platform text, current_value numeric, previous_value numeric, change_ratio numeric,
  period_from date, period_to date)
language sql stable security invoker set search_path = '' as $$
  with t as (
    select m.tenant_id
      from core.memberships m
     where m.user_id = auth.uid() and m.role in ('owner', 'manager', 'viewer')
     limit 1
  ),
  p as (
    select t.tenant_id,
           core.local_date(t.tenant_id, now()) - p_days as d0,
           core.local_date(t.tenant_id, now()) - 1      as d1
      from t
  ),
  k as (
    select s.* from p, metrics.kpi_summary(p.tenant_id, p.d0, p.d1) s
  )
  select d.key, d.name, d.unit, d.funnel_stage, d.sum_across_platforms,
         k.platform, k.current_value, k.previous_value, k.change_ratio,
         p.d0, p.d1
    from metrics.metric_definitions d
    cross join p
    left join k on k.metric_key = d.key
   order by d.key, k.platform
$$;
revoke execute on function core.dashboard_kpis(integer) from public, anon;
grant execute on function core.dashboard_kpis(integer) to authenticated, service_role;
