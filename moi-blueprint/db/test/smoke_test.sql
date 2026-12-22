-- Smoke test for schema.sql. Run after test/supabase_stub.sql + schema.sql:
--   psql -v ON_ERROR_STOP=1 -f test/supabase_stub.sql -f schema.sql -f test/smoke_test.sql
-- Every check raises an exception on failure; the run ends with "SMOKE TEST PASSED".
\set ON_ERROR_STOP 1

-- ---------------------------------------------------------------------------
-- Fixtures (as postgres / service role: RLS bypassed)
-- ---------------------------------------------------------------------------
insert into core.tenants (id, slug, name) values
  ('00000000-0000-0000-0000-0000000000a1', 'moi', 'MOI Beauty Medspa'),
  ('00000000-0000-0000-0000-0000000000b2', 'spa-b', 'Spa B');

-- users: owner, manager, medical reviewer, creator, viewer (MOI) and an owner of Spa B
insert into core.memberships (tenant_id, user_id, role) values
  ('00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000001', 'owner'),
  ('00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000002', 'manager'),
  ('00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000003', 'medical_reviewer'),
  ('00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000004', 'creator'),
  ('00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-000000000005', 'viewer'),
  ('00000000-0000-0000-0000-0000000000b2', '20000000-0000-0000-0000-000000000001', 'owner');

insert into core.services (id, tenant_id, name, category) values
  ('30000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'Brow Restoration', 'brows');

insert into core.platform_accounts (id, tenant_id, platform, external_id, handle) values
  ('40000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'instagram', '178414', '@moibeauty');

insert into content.campaigns (id, tenant_id, name, utm_campaign, service_id) values
  ('50000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'Signature Brow Restoration', 'brow-restoration-q1', '30000000-0000-0000-0000-000000000001');

insert into content.content_items (id, tenant_id, code, title, service_id, campaign_id, goal, requires_medical_review, owner_id) values
  ('60000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'BR-0142', 'Sửa chân mày cũ: 3 dấu hiệu',
   '30000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', 'conversion', true,
   '10000000-0000-0000-0000-000000000004');

insert into content.content_versions (id, tenant_id, content_item_id, platform, tracking_code, caption, destination_url, utm_campaign, status) values
  ('70000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '60000000-0000-0000-0000-000000000001',
   'instagram', 'BR-0142-IG', 'Caption v1', 'https://moibeauty.example/brow-assessment', 'brow-restoration-q1', 'review');

-- ---------------------------------------------------------------------------
-- 1. Tenant isolation: a child row cannot point into another tenant
-- ---------------------------------------------------------------------------
do $$ begin
  begin
    insert into content.content_versions (tenant_id, content_item_id, platform, tracking_code)
    values ('00000000-0000-0000-0000-0000000000b2', '60000000-0000-0000-0000-000000000001', 'tiktok', 'X-1');
    raise exception 'FAIL: cross-tenant FK accepted';
  exception when foreign_key_violation then null; end;
end $$;

-- 2. UTM link is built from the version
do $$ declare u text; begin
  select content.tracked_url(v) into u from content.content_versions v where id = '70000000-0000-0000-0000-000000000001';
  if u <> 'https://moibeauty.example/brow-assessment?utm_source=instagram&utm_medium=organic&utm_campaign=brow-restoration-q1&utm_content=br-0142-ig'
  then raise exception 'FAIL: tracked_url = %', u; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Approval rules
-- ---------------------------------------------------------------------------
-- 3a. no approvals -> cannot approve
do $$ begin
  begin
    update content.content_versions set status = 'approved' where id = '70000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: approved without marketing approval';
  exception when raise_exception then
    if sqlerrm not like '%marketing approval%' then raise; end if;
  end;
end $$;

insert into governance.approvals (tenant_id, version_id, revision, approval_type, decision, decided_by, decided_at) values
  ('00000000-0000-0000-0000-0000000000a1', '70000000-0000-0000-0000-000000000001', 1, 'marketing', 'approved', '10000000-0000-0000-0000-000000000002', now());

-- 3b. marketing only, item requires medical -> still blocked
do $$ begin
  begin
    update content.content_versions set status = 'approved' where id = '70000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: approved without medical approval';
  exception when raise_exception then
    if sqlerrm not like '%medical approval%' then raise; end if;
  end;
end $$;

insert into governance.approvals (tenant_id, version_id, revision, approval_type, decision, decided_by, decided_at) values
  ('00000000-0000-0000-0000-0000000000a1', '70000000-0000-0000-0000-000000000001', 1, 'medical', 'approved', '10000000-0000-0000-0000-000000000003', now());

-- 3c. a before/after asset with no consent -> blocked
insert into content.assets (id, tenant_id, kind, title, storage_path) values
  ('80000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'before_after', 'BA client 0142', 'assets/ba-0142.mp4');
insert into content.version_assets (tenant_id, version_id, asset_id) values
  ('00000000-0000-0000-0000-0000000000a1', '70000000-0000-0000-0000-000000000001', '80000000-0000-0000-0000-000000000001');
do $$ begin
  begin
    update content.content_versions set status = 'approved' where id = '70000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: approved with unconsented before/after';
  exception when raise_exception then
    if sqlerrm not like '%without valid consent%' then raise; end if;
  end;
end $$;

-- 3d. add consent -> approval goes through
insert into content.consents (id, tenant_id, ghl_contact_id, signed_on, scope, expires_on, document_path) values
  ('90000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'ghl_c_123', current_date - 10,
   '{social_organic}', current_date + 365, 'consents/ghl_c_123.pdf');
update content.assets set consent_id = '90000000-0000-0000-0000-000000000001' where id = '80000000-0000-0000-0000-000000000001';
update content.content_versions set status = 'approved' where id = '70000000-0000-0000-0000-000000000001';

-- 3e. editing the caption after approval sends it back to review, bumps revision, keeps history
update content.content_versions set caption = 'Caption v2' where id = '70000000-0000-0000-0000-000000000001';
do $$ declare st text; rev int; hist int; begin
  select status, revision into st, rev from content.content_versions where id = '70000000-0000-0000-0000-000000000001';
  select count(*) into hist from content.version_revisions where version_id = '70000000-0000-0000-0000-000000000001';
  if st <> 'review' or rev <> 2 or hist <> 1 then
    raise exception 'FAIL: edit after approval -> status %, revision %, history rows %', st, rev, hist;
  end if;
end $$;

-- 3f. the old approvals were for revision 1, so revision 2 cannot be approved yet
do $$ begin
  begin
    update content.content_versions set status = 'approved' where id = '70000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: revision 2 approved with revision 1 approvals';
  exception when raise_exception then
    if sqlerrm not like '%marketing approval%' then raise; end if;
  end;
end $$;

-- 3g. rejection needs a reason
do $$ begin
  begin
    insert into governance.approvals (tenant_id, version_id, revision, approval_type, decision, decided_by, decided_at)
    values ('00000000-0000-0000-0000-0000000000a1', '70000000-0000-0000-0000-000000000001', 2, 'marketing', 'rejected',
            '10000000-0000-0000-0000-000000000002', now());
    raise exception 'FAIL: rejection without reason accepted';
  exception when check_violation then null; end;
end $$;

-- 4. Audit log records the changes and is append-only
do $$ declare n int; begin
  select count(*) into n from governance.audit_log where entity_type = 'content.content_versions';
  if n < 3 then raise exception 'FAIL: audit rows for versions = %', n; end if;
  begin
    delete from governance.audit_log;
    raise exception 'FAIL: audit_log delete allowed';
  exception when raise_exception then
    if sqlerrm not like '%append-only%' then raise; end if;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Metrics, funnel, KPI summary, attribution
-- ---------------------------------------------------------------------------
update content.content_versions set status = 'published' where id = '70000000-0000-0000-0000-000000000001';
insert into content.publications (id, tenant_id, version_id, platform_account_id, scheduled_at, status, external_post_id, published_at) values
  ('a0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '70000000-0000-0000-0000-000000000001',
   '40000000-0000-0000-0000-000000000001', now() - interval '10 days', 'published', 'ig_9001', now() - interval '10 days');
insert into content.creative_attributes (tenant_id, version_id, format, duration_sec, cta_type) values
  ('00000000-0000-0000-0000-0000000000a1', '70000000-0000-0000-0000-000000000001', 'educational', 40, 'brow_assessment');

insert into metrics.post_snapshots (tenant_id, publication_id, captured_at, post_age_hours, views, reach, likes, comments, shares, saves, avg_view_duration_sec) values
  ('00000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-000000000001', now() - interval '9 days', 24,  3000, 2500, 100, 10, 20, 30, 12),
  ('00000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-000000000001', now() - interval '3 days', 168, 9000, 8000, 300, 40, 60, 100, 14),
  ('00000000-0000-0000-0000-0000000000a1', 'a0000000-0000-0000-0000-000000000001', now(),                     240, 9500, 8200, 310, 41, 61, 101, 14);

-- missing metric stays NULL (likes NULL here), engagement still computed from what exists
do $$ declare er numeric; rr numeric; n int; begin
  select count(*) into n from metrics.v_post_at_age where publication_id = 'a0000000-0000-0000-0000-000000000001';
  if n <> 2 then raise exception 'FAIL: expected 24h and 7d rows only (no 30d yet), got %', n; end if;
  select engagement_rate, retention_ratio into er, rr from metrics.v_post_at_age
   where publication_id = 'a0000000-0000-0000-0000-000000000001' and age_label = '7d';
  if round(er, 4) <> 0.0625 or round(rr, 2) <> 0.35 then raise exception 'FAIL: 7d engagement % retention %', er, rr; end if;
end $$;

insert into crm.leads (id, tenant_id, ghl_contact_id, created_at_source, is_qualified, qualified_at, attribution_method, source_platform, source_version_id, source_campaign_id) values
  ('b0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'ghl_c_201', now() - interval '5 days', true, now() - interval '4 days',
   'utm', 'instagram', '70000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001'),
  ('b0000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', 'ghl_c_202', now() - interval '4 days', false, null,
   'unknown', null, null, null);
insert into crm.touchpoints (id, tenant_id, lead_id, occurred_at, touch_type, platform, version_id) values
  ('c0000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'b0000000-0000-0000-0000-000000000001', now() - interval '7 days', 'link_click', 'tiktok', null),
  ('c0000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', 'b0000000-0000-0000-0000-000000000001', now() - interval '5 days', 'form_submit', 'instagram', '70000000-0000-0000-0000-000000000001');
insert into crm.appointments (tenant_id, ghl_appointment_id, lead_id, service_id, booked_at, scheduled_for, status) values
  ('00000000-0000-0000-0000-0000000000a1', 'ghl_a_1', 'b0000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000001',
   now() - interval '4 days', now() - interval '1 day', 'showed');
insert into crm.transactions (tenant_id, source, external_id, lead_id, service_id, amount, occurred_at) values
  ('00000000-0000-0000-0000-0000000000a1', 'ghl', 'inv_1', 'b0000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000001', 650, now() - interval '1 day');
insert into crm.marketing_costs (tenant_id, cost_date, cost_type, amount) values
  ('00000000-0000-0000-0000-0000000000a1', current_date - 3, 'production', 200);

do $$ declare n int; c numeric; begin
  n := crm.rebuild_attribution('00000000-0000-0000-0000-0000000000a1');
  if n <> 4 then raise exception 'FAIL: attribution rows % (want 1 first + 1 last + 2 linear)', n; end if;
  select credit into c from crm.attribution_credits where model = 'first_touch';
  if c <> 1 then raise exception 'FAIL: first-touch credit %', c; end if;
  if (select touchpoint_id from crm.attribution_credits where model = 'first_touch') <> 'c0000000-0000-0000-0000-000000000001'
  then raise exception 'FAIL: first touch should be the TikTok click'; end if;
end $$;

do $$ declare r record; got int := 0; begin
  for r in select * from metrics.kpi_summary('00000000-0000-0000-0000-0000000000a1', current_date - 29, current_date) loop
    got := got + 1;
    if r.metric_key = 'revenue' and r.current_value <> 650 then raise exception 'FAIL: revenue %', r.current_value; end if;
    if r.metric_key = 'booking_conversion' and r.current_value <> 0.5 then raise exception 'FAIL: booking conversion %', r.current_value; end if;
    if r.metric_key = 'marketing_roi' and r.current_value <> 2.25 then raise exception 'FAIL: ROI %', r.current_value; end if;
    if r.metric_key = 'cost_per_booking' and r.current_value <> 200 then raise exception 'FAIL: cost per booking %', r.current_value; end if;
  end loop;
  if got < 6 then raise exception 'FAIL: kpi_summary returned % rows', got; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Row-level security, acting as signed-in users
-- ---------------------------------------------------------------------------
set role authenticated;

-- Spa B owner sees nothing of MOI
set request.jwt.claim.sub = '20000000-0000-0000-0000-000000000001';
do $$ begin
  if (select count(*) from content.content_items) <> 0 then raise exception 'FAIL: Spa B sees MOI content'; end if;
  if (select count(*) from core.tenants) <> 1 then raise exception 'FAIL: Spa B sees other tenants'; end if;
end $$;

-- Viewer: sees content and metrics, not leads, revenue or before/after; gets aggregates via function
set request.jwt.claim.sub = '10000000-0000-0000-0000-000000000005';
do $$ declare n bigint; begin
  if (select count(*) from content.content_items) <> 1 then raise exception 'FAIL: viewer cannot see content'; end if;
  if (select count(*) from metrics.post_snapshots) <> 3 then raise exception 'FAIL: viewer cannot see metrics'; end if;
  if (select count(*) from crm.leads) <> 0 then raise exception 'FAIL: viewer sees leads'; end if;
  if (select count(*) from crm.transactions) <> 0 then raise exception 'FAIL: viewer sees revenue'; end if;
  if (select count(*) from content.assets) <> 0 then raise exception 'FAIL: viewer sees before/after asset'; end if;
  select sum(leads) into n from crm.funnel_summary('00000000-0000-0000-0000-0000000000a1', current_date - 29, current_date);
  if n <> 2 then raise exception 'FAIL: viewer funnel_summary leads %', n; end if;
end $$;

-- Creator: can edit own version up to review, cannot approve or publish it
set request.jwt.claim.sub = '10000000-0000-0000-0000-000000000004';
do $$ begin
  if (select count(*) from content.assets) <> 1 then raise exception 'FAIL: creator cannot see before/after to edit'; end if;
  if (select count(*) from crm.leads) <> 0 then raise exception 'FAIL: creator sees leads'; end if;
  begin
    update content.content_versions set status = 'scheduled' where id = '70000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: creator scheduled a post';
  exception when insufficient_privilege then null; end;
end $$;

-- Manager: sees leads and revenue
set request.jwt.claim.sub = '10000000-0000-0000-0000-000000000002';
do $$ begin
  if (select count(*) from crm.leads) <> 2 then raise exception 'FAIL: manager cannot see leads'; end if;
  if (select count(*) from governance.audit_log) <> 0 then raise exception 'FAIL: manager reads audit log'; end if;
end $$;

-- Medical reviewer cannot decide a marketing approval
set request.jwt.claim.sub = '10000000-0000-0000-0000-000000000003';
do $$ declare n int; begin
  update governance.approvals set decision = 'rejected', reason = 'x', decided_by = auth.uid(), decided_at = now()
   where approval_type = 'marketing';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL: medical reviewer changed a marketing approval'; end if;
end $$;

reset role;
select 'SMOKE TEST PASSED' as result;
