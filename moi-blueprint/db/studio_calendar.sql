-- Sprint 2: what Content Studio and the content calendar need.
-- Applied after schema.sql (migration moi_mi_06_studio_calendar).

-- A version can be planned for a time before any publication exists
-- (no platform account is connected yet, or GHL scheduling comes later).
alter table content.content_versions add column if not exists planned_at timestamptz;
create index if not exists content_versions_planned_idx
  on content.content_versions (tenant_id, planned_at) where planned_at is not null;

-- Short item codes: MOI-0001, MOI-0002, ... per tenant.
create table if not exists content.code_counters (
  tenant_id  uuid primary key references core.tenants(id) on delete cascade,
  last_value integer not null default 0
);
alter table content.code_counters enable row level security;
grant all on content.code_counters to service_role;

create or replace function content.fill_item_code() returns trigger
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if new.code is null or new.code = '' then
    insert into content.code_counters as c (tenant_id, last_value) values (new.tenant_id, 1)
    on conflict (tenant_id) do update set last_value = c.last_value + 1
    returning last_value into n;
    new.code := 'MOI-' || lpad(n::text, 4, '0');
  end if;
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end $$;
alter table content.content_items alter column code set default '';
drop trigger if exists trg_items_fill_code on content.content_items;
create trigger trg_items_fill_code before insert on content.content_items
  for each row execute function content.fill_item_code();

-- Tracking code per version: <item code>-<platform>[-<label>][-<language>], e.g. MOI-0007-IG,
-- MOI-0007-TT-B-VI. utm_campaign defaults to the item's campaign.
create or replace function content.fill_version_codes() returns trigger
language plpgsql set search_path = '' as $$
declare
  item_code text;
  campaign_slug text;
begin
  select i.code, c.utm_campaign into item_code, campaign_slug
    from content.content_items i
    left join content.campaigns c on c.tenant_id = i.tenant_id and c.id = i.campaign_id
   where i.tenant_id = new.tenant_id and i.id = new.content_item_id;

  if new.tracking_code is null or new.tracking_code = '' then
    new.tracking_code := item_code || '-' ||
      case new.platform
        when 'facebook' then 'FB' when 'instagram' then 'IG' when 'tiktok' then 'TT'
        when 'youtube' then 'YT' when 'threads' then 'TH' when 'google_business' then 'GB'
        when 'website' then 'WEB' else 'OT' end
      || case when new.label <> 'A' then '-' || upper(new.label) else '' end
      || case when new.language <> 'en' then '-' || upper(new.language) else '' end;
  end if;
  if new.utm_campaign is null then
    new.utm_campaign := campaign_slug;
  end if;
  return new;
end $$;
alter table content.content_versions alter column tracking_code set default '';
drop trigger if exists trg_versions_fill_codes on content.content_versions;
create trigger trg_versions_fill_codes before insert on content.content_versions
  for each row execute function content.fill_version_codes();

-- Calendar feed: one row per version that is planned, scheduled or published,
-- with the time that matters (publication time if there is one, else the plan).
create or replace view content.calendar_entries
with (security_invoker = true) as
select v.tenant_id,
       v.id                as version_id,
       i.id                as item_id,
       i.code              as item_code,
       i.title,
       v.platform,
       v.language,
       v.label,
       v.tracking_code,
       v.status            as version_status,
       i.requires_medical_review,
       p.status            as publication_status,
       coalesce(p.published_at, p.scheduled_at, v.planned_at) as slot_at
  from content.content_versions v
  join content.content_items i on i.tenant_id = v.tenant_id and i.id = v.content_item_id
  left join lateral (
    select pub.status, pub.scheduled_at, pub.published_at
      from content.publications pub
     where pub.tenant_id = v.tenant_id and pub.version_id = v.id
     order by pub.created_at desc
     limit 1) p on true
 where coalesce(p.published_at, p.scheduled_at, v.planned_at) is not null;
grant select on content.calendar_entries to authenticated, service_role;

-- Exposing core/content to the Data API made definer functions callable; lock them down
-- (migration moi_mi_07_revoke_definer_execute).
revoke execute on function core.has_role(uuid, core.app_role[]) from public, anon;
revoke execute on function core.is_member(uuid) from public, anon;
grant execute on function core.has_role(uuid, core.app_role[]) to authenticated, service_role;
grant execute on function core.is_member(uuid) to authenticated, service_role;
revoke execute on function content.fill_item_code() from public, anon, authenticated;

-- Editing a caption through the API wrote version_revisions as the signed-in user, which RLS
-- refused. The trigger now writes as its owner (migration moi_mi_08_revision_trigger_definer).
alter function content.version_edit_resets_review() security definer;
revoke execute on function content.version_edit_resets_review() from public, anon, authenticated;
