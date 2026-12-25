-- Sprint 3: approval workflow (migration moi_mi_09_approvals).
-- Decisions go through content.decide_version so every rule is checked in one place:
--   marketing: owner or manager; medical: owner or medical_reviewer, only when the item needs it.
--   A decision is for the version's current revision; editing the caption bumps the revision
--   and sends it back to review, so old approvals stop counting.

create or replace function content.decide_version(
  p_version_id uuid,
  p_type governance.approval_type,
  p_decision governance.decision,
  p_reason text default null)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  needs_medical boolean;
  marketing_ok boolean;
  medical_ok boolean;
  new_status content.content_status;
  item_status content.content_status;
begin
  if p_decision = 'pending' then
    raise exception 'Decision must be approved or rejected';
  end if;

  select cv.tenant_id, cv.id, cv.content_item_id, cv.revision, cv.status, ci.requires_medical_review
    into v
    from content.content_versions cv
    join content.content_items ci on ci.tenant_id = cv.tenant_id and ci.id = cv.content_item_id
   where cv.id = p_version_id
   for update of cv;
  if not found then
    raise exception 'Version not found';
  end if;

  if p_type = 'marketing' and not core.has_role(v.tenant_id, '{owner,manager}') then
    raise exception 'Only the owner or a manager can give the marketing decision';
  end if;
  if p_type = 'medical' and not core.has_role(v.tenant_id, '{owner,medical_reviewer}') then
    raise exception 'Only the owner or a medical reviewer can give the medical decision';
  end if;
  if p_type = 'medical' and not v.requires_medical_review then
    raise exception 'This post does not need a medical review';
  end if;
  if v.status <> 'review' then
    raise exception 'Only posts waiting for review can be decided (now: %)', v.status;
  end if;
  if p_decision = 'rejected' and coalesce(length(trim(p_reason)), 0) = 0 then
    raise exception 'A reason is required to send a post back';
  end if;

  insert into governance.approvals as a
    (tenant_id, version_id, revision, approval_type, decision, decided_by, decided_at, reason)
  values (v.tenant_id, v.id, v.revision, p_type, p_decision, auth.uid(), now(), nullif(trim(p_reason), ''))
  on conflict (tenant_id, version_id, revision, approval_type) do update
    set decision = excluded.decision, decided_by = excluded.decided_by,
        decided_at = excluded.decided_at, reason = excluded.reason;

  needs_medical := v.requires_medical_review;
  select bool_or(approval_type = 'marketing' and decision = 'approved'),
         bool_or(approval_type = 'medical' and decision = 'approved')
    into marketing_ok, medical_ok
    from governance.approvals
   where tenant_id = v.tenant_id and version_id = v.id and revision = v.revision;

  if p_decision = 'rejected' then
    new_status := 'rejected';
  elsif coalesce(marketing_ok, false) and (not needs_medical or coalesce(medical_ok, false)) then
    new_status := 'approved';   -- content.enforce_approval_rules re-checks consent and compliance
  else
    new_status := 'review';
  end if;

  if new_status <> v.status then
    update content.content_versions set status = new_status where id = v.id;
  end if;

  -- The item follows its versions: any sent back -> rejected, all approved or later -> approved.
  select case
           when bool_or(status = 'rejected') then 'rejected'
           when bool_and(status in ('approved', 'scheduled', 'published')) then 'approved'
           else 'review' end::content.content_status
    into item_status
    from content.content_versions
   where tenant_id = v.tenant_id and content_item_id = v.content_item_id;
  update content.content_items set status = item_status
   where tenant_id = v.tenant_id and id = v.content_item_id and status is distinct from item_status;

  return new_status::text;
end $$;

revoke execute on function content.decide_version(uuid, governance.approval_type, governance.decision, text)
  from public, anon;
grant execute on function content.decide_version(uuid, governance.approval_type, governance.decision, text)
  to authenticated, service_role;

-- Review queue and history: one row per version with its decisions for the current revision.
create or replace view content.review_items
with (security_invoker = true) as
select v.tenant_id,
       v.id               as version_id,
       i.id               as item_id,
       i.code             as item_code,
       i.title,
       i.key_message,
       i.cta,
       i.requires_medical_review,
       i.owner_id,
       i.due_on,
       v.platform,
       v.language,
       v.label,
       v.tracking_code,
       v.caption,
       v.hashtags,
       v.destination_url,
       content.tracked_url(v) as tracked_url,
       v.planned_at,
       v.status,
       v.revision,
       v.updated_at,
       m.decision         as marketing_decision,
       m.reason           as marketing_reason,
       m.decided_at       as marketing_decided_at,
       md.decision        as medical_decision,
       md.reason          as medical_reason,
       md.decided_at      as medical_decided_at,
       cc.result          as compliance_result,
       cc.findings        as compliance_findings
  from content.content_versions v
  join content.content_items i on i.tenant_id = v.tenant_id and i.id = v.content_item_id
  left join governance.approvals m
    on m.tenant_id = v.tenant_id and m.version_id = v.id and m.revision = v.revision and m.approval_type = 'marketing'
  left join governance.approvals md
    on md.tenant_id = v.tenant_id and md.version_id = v.id and md.revision = v.revision and md.approval_type = 'medical'
  left join lateral (
    select c.result, c.findings from governance.compliance_checks c
     where c.tenant_id = v.tenant_id and c.version_id = v.id and c.revision = v.revision
     order by c.checked_at desc limit 1) cc on true
 where v.status in ('review', 'approved', 'rejected', 'scheduled', 'published');
grant select on content.review_items to authenticated, service_role;
