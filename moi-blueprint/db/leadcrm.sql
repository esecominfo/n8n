-- leadcrm: a small lead CRM for MOI staff, in the moi-data Supabase project.
-- Separate from public (check-in app) and crm (marketing mirror of GHL).
-- Contact details live here; treatment or medical details do not.

create schema if not exists leadcrm;

-- ---------------------------------------------------------------------------
-- Staff who may use the CRM. A Supabase Auth user can do nothing here until
-- an admin adds a row for them.
-- ---------------------------------------------------------------------------
create table leadcrm.staff (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  display_name text not null,
  role         text not null default 'staff' check (role in ('admin', 'staff')),
  active       boolean not null default true,
  created_at   timestamptz not null default now()
);

create or replace function leadcrm.is_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from leadcrm.staff where user_id = auth.uid() and active)
$$;

create or replace function leadcrm.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from leadcrm.staff where user_id = auth.uid() and active and role = 'admin')
$$;

-- ---------------------------------------------------------------------------
-- Lookups
-- ---------------------------------------------------------------------------
create table leadcrm.pipeline_stages (
  id         smallint generated always as identity primary key,
  name       text not null unique,
  position   smallint not null unique,
  is_won     boolean not null default false,
  is_lost    boolean not null default false,
  check (not (is_won and is_lost))
);

create table leadcrm.sources (
  id     smallint generated always as identity primary key,
  name   text not null unique,
  active boolean not null default true
);

create table leadcrm.services (
  id     smallint generated always as identity primary key,
  name   text not null unique,
  active boolean not null default true
);

-- ---------------------------------------------------------------------------
-- Leads
-- ---------------------------------------------------------------------------
create table leadcrm.leads (
  id                 uuid primary key default gen_random_uuid(),
  full_name          text not null check (length(trim(full_name)) > 0),
  phone              text check (phone ~ '^\+[1-9][0-9]{7,14}$'),  -- E.164, e.g. +17145550123
  email              text check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  preferred_language text not null default 'en' check (preferred_language in ('en', 'vi', 'es')),
  source_id          smallint references leadcrm.sources (id),
  service_id         smallint references leadcrm.services (id),
  stage_id           smallint not null references leadcrm.pipeline_stages (id),
  owner_id           uuid references leadcrm.staff (user_id) on delete set null,
  estimated_value    numeric(10, 2) check (estimated_value >= 0),
  next_follow_up_at  timestamptz,
  lost_reason        text,
  sms_consent        boolean not null default false,
  email_consent      boolean not null default false,
  utm_source         text,
  utm_medium         text,
  utm_campaign       text,
  utm_content        text,
  ghl_contact_id     text unique,
  created_by         uuid references leadcrm.staff (user_id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  check (phone is not null or email is not null)
);

create unique index leads_phone_key on leadcrm.leads (phone) where phone is not null;
create unique index leads_email_key on leadcrm.leads (lower(email)) where email is not null;
create index leads_stage_idx on leadcrm.leads (stage_id);
create index leads_owner_idx on leadcrm.leads (owner_id);
create index leads_follow_up_idx on leadcrm.leads (next_follow_up_at) where next_follow_up_at is not null;
create index leads_created_idx on leadcrm.leads (created_at desc);

-- ---------------------------------------------------------------------------
-- Activity log (calls, messages, notes, stage changes)
-- ---------------------------------------------------------------------------
create table leadcrm.activities (
  id          bigint generated always as identity primary key,
  lead_id     uuid not null references leadcrm.leads (id) on delete cascade,
  kind        text not null check (kind in ('call', 'sms', 'email', 'note', 'meeting', 'stage_change')),
  body        text,
  from_stage  smallint references leadcrm.pipeline_stages (id),
  to_stage    smallint references leadcrm.pipeline_stages (id),
  created_by  uuid references leadcrm.staff (user_id) on delete set null,
  created_at  timestamptz not null default now()
);
create index activities_lead_idx on leadcrm.activities (lead_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Follow-up tasks
-- ---------------------------------------------------------------------------
create table leadcrm.tasks (
  id           bigint generated always as identity primary key,
  lead_id      uuid not null references leadcrm.leads (id) on delete cascade,
  title        text not null check (length(trim(title)) > 0),
  due_at       timestamptz,
  assigned_to  uuid references leadcrm.staff (user_id) on delete set null,
  done_at      timestamptz,
  created_by   uuid references leadcrm.staff (user_id) on delete set null,
  created_at   timestamptz not null default now()
);
create index tasks_open_idx on leadcrm.tasks (assigned_to, due_at) where done_at is null;
create index tasks_lead_idx on leadcrm.tasks (lead_id);

-- ---------------------------------------------------------------------------
-- Triggers: updated_at, creator stamps, stage-change log
-- ---------------------------------------------------------------------------
create or replace function leadcrm.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

create or replace function leadcrm.stamp_created_by() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.created_by is null then
    new.created_by := auth.uid();
  end if;
  return new;
end $$;

create or replace function leadcrm.log_stage_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.stage_id is distinct from old.stage_id then
    insert into leadcrm.activities (lead_id, kind, from_stage, to_stage, created_by)
    values (new.id, 'stage_change', old.stage_id, new.stage_id, auth.uid());
  end if;
  return new;
end $$;

create trigger leads_touch before update on leadcrm.leads
  for each row execute function leadcrm.touch_updated_at();
create trigger leads_stamp before insert on leadcrm.leads
  for each row execute function leadcrm.stamp_created_by();
create trigger leads_stage_log after update of stage_id on leadcrm.leads
  for each row execute function leadcrm.log_stage_change();
create trigger activities_stamp before insert on leadcrm.activities
  for each row execute function leadcrm.stamp_created_by();
create trigger tasks_stamp before insert on leadcrm.tasks
  for each row execute function leadcrm.stamp_created_by();

-- ---------------------------------------------------------------------------
-- Row level security: active staff read and write; only admins delete leads
-- and manage staff and lookups. Activities are append-only for staff.
-- ---------------------------------------------------------------------------
alter table leadcrm.staff           enable row level security;
alter table leadcrm.pipeline_stages enable row level security;
alter table leadcrm.sources         enable row level security;
alter table leadcrm.services        enable row level security;
alter table leadcrm.leads           enable row level security;
alter table leadcrm.activities      enable row level security;
alter table leadcrm.tasks           enable row level security;

create policy staff_read  on leadcrm.staff for select to authenticated using (leadcrm.is_staff());
create policy staff_admin on leadcrm.staff for all    to authenticated using (leadcrm.is_admin()) with check (leadcrm.is_admin());

create policy stages_read    on leadcrm.pipeline_stages for select to authenticated using (leadcrm.is_staff());
create policy stages_admin   on leadcrm.pipeline_stages for all    to authenticated using (leadcrm.is_admin()) with check (leadcrm.is_admin());
create policy sources_read   on leadcrm.sources         for select to authenticated using (leadcrm.is_staff());
create policy sources_admin  on leadcrm.sources         for all    to authenticated using (leadcrm.is_admin()) with check (leadcrm.is_admin());
create policy services_read  on leadcrm.services        for select to authenticated using (leadcrm.is_staff());
create policy services_admin on leadcrm.services        for all    to authenticated using (leadcrm.is_admin()) with check (leadcrm.is_admin());

create policy leads_read   on leadcrm.leads for select to authenticated using (leadcrm.is_staff());
create policy leads_insert on leadcrm.leads for insert to authenticated with check (leadcrm.is_staff());
create policy leads_update on leadcrm.leads for update to authenticated using (leadcrm.is_staff()) with check (leadcrm.is_staff());
create policy leads_delete on leadcrm.leads for delete to authenticated using (leadcrm.is_admin());

create policy activities_read   on leadcrm.activities for select to authenticated using (leadcrm.is_staff());
create policy activities_insert on leadcrm.activities for insert to authenticated with check (leadcrm.is_staff());

create policy tasks_read   on leadcrm.tasks for select to authenticated using (leadcrm.is_staff());
create policy tasks_insert on leadcrm.tasks for insert to authenticated with check (leadcrm.is_staff());
create policy tasks_update on leadcrm.tasks for update to authenticated using (leadcrm.is_staff()) with check (leadcrm.is_staff());
create policy tasks_delete on leadcrm.tasks for delete to authenticated using (leadcrm.is_staff());

-- ---------------------------------------------------------------------------
-- Grants (RLS still decides which rows). anon gets nothing.
-- ---------------------------------------------------------------------------
grant usage on schema leadcrm to authenticated, service_role;
grant select, insert, update, delete on all tables in schema leadcrm to authenticated;
grant usage on all sequences in schema leadcrm to authenticated;
grant all on all tables in schema leadcrm to service_role;
grant all on all sequences in schema leadcrm to service_role;
revoke all on function leadcrm.is_staff(), leadcrm.is_admin() from public;
grant execute on function leadcrm.is_staff(), leadcrm.is_admin() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Seed lookups
-- ---------------------------------------------------------------------------
insert into leadcrm.pipeline_stages (name, position, is_won, is_lost) values
  ('Mới',           1, false, false),
  ('Đã liên hệ',    2, false, false),
  ('Đã tư vấn',     3, false, false),
  ('Đã đặt lịch',   4, false, false),
  ('Đã đến',        5, false, false),
  ('Thành khách',   6, true,  false),
  ('Mất',           7, false, true);

insert into leadcrm.sources (name) values
  ('Facebook'), ('Instagram'), ('TikTok'), ('YouTube'), ('Google'),
  ('Website'), ('Walk-in'), ('Giới thiệu'), ('Khác');

insert into leadcrm.services (name) values
  ('Chân mày'), ('Môi'), ('Mí mắt'), ('Xóa xăm'), ('Chăm sóc da'), ('Khác');
