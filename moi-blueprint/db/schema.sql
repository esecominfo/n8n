-- =============================================================================
-- MOI Marketing Intelligence Platform — Database Schema v0.1
-- Target: PostgreSQL 15+ on Supabase (auth.users, auth.uid(), Vault).
-- Scope: Phase 1–3 in full, Phase 4 tables as a frame.
--
-- Rules carried through every table (see the Database Schema doc):
--   * Every business row has tenant_id; child rows reference parents through
--     (tenant_id, id) so a row can never point into another tenant.
--   * Four data layers: raw (API payloads), normalized (metrics, crm, content),
--     ai (model output, with model + confidence), forecast.
--   * No PHI: names, phones, emails and treatment notes stay in GHL.
--     We keep only GHL ids, sources, services, timestamps and amounts.
--   * All timestamps are timestamptz (UTC). Report dates use the tenant's
--     timezone (America/Los_Angeles for MOI).
--   * A metric a platform does not provide is NULL, never 0.
--   * Ingestion tables carry a unique external id so n8n reruns are idempotent.
--   * n8n and other back-end jobs connect with the service role, which
--     bypasses RLS; people connect as `authenticated` and RLS applies.
-- =============================================================================

create extension if not exists pgcrypto;

create schema if not exists core;
create schema if not exists content;
create schema if not exists raw;
create schema if not exists metrics;
create schema if not exists crm;
create schema if not exists governance;
create schema if not exists intel;
create schema if not exists ai;

-- -----------------------------------------------------------------------------
-- Enums
-- -----------------------------------------------------------------------------
create type core.app_role as enum
  ('owner', 'manager', 'medical_reviewer', 'creator', 'viewer', 'guest');

create type core.platform as enum
  ('facebook', 'instagram', 'tiktok', 'youtube', 'threads',
   'google_business', 'website', 'other');

create type content.content_status as enum
  ('idea', 'planning', 'producing', 'review', 'approved',
   'scheduled', 'published', 'rejected', 'failed', 'archived');

create type content.funnel_goal as enum
  ('awareness', 'engagement', 'consideration', 'conversion');

create type content.asset_kind as enum
  ('raw_video', 'edited_video', 'image', 'before_after', 'thumbnail',
   'broll', 'logo', 'template', 'voiceover', 'document', 'other');

create type content.publish_channel as enum
  ('platform_api', 'ghl_social_planner', 'manual');

create type content.publication_status as enum
  ('scheduled', 'publishing', 'published', 'failed', 'cancelled');

create type crm.attribution_method as enum
  ('utm', 'tracking_code', 'self_reported', 'unknown');

create type crm.attribution_model as enum
  ('first_touch', 'last_touch', 'linear');

create type crm.appointment_status as enum
  ('booked', 'confirmed', 'showed', 'no_show', 'cancelled', 'rescheduled');

create type governance.approval_type as enum ('marketing', 'medical');
create type governance.decision as enum ('pending', 'approved', 'rejected');
create type governance.check_result as enum ('pass', 'warn', 'block');

-- -----------------------------------------------------------------------------
-- Shared helpers
-- -----------------------------------------------------------------------------
-- Enum labels never change, so this cast is safe to mark immutable
-- (needed for generated columns).
create or replace function core.platform_slug(p core.platform) returns text
language sql immutable as $$ select p::text $$;

create or replace function core.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- =============================================================================
-- CORE: tenants, people, roles, platform accounts, services
-- =============================================================================
create table core.tenants (
  id          uuid primary key default gen_random_uuid(),
  slug        text not null unique check (slug ~ '^[a-z0-9-]{2,40}$'),
  name        text not null,
  industry    text not null default 'medspa',
  timezone    text not null default 'America/Los_Angeles',
  locale      text not null default 'vi',
  settings    jsonb not null default '{}'::jsonb,  -- alert thresholds, posting cadence
  created_at  timestamptz not null default now()
);

-- One row per (person, role); a person can hold several roles in a tenant.
create table core.memberships (
  tenant_id     uuid not null references core.tenants(id) on delete cascade,
  user_id       uuid not null,             -- auth.users.id
  role          core.app_role not null,
  display_name  text,
  created_at    timestamptz not null default now(),
  primary key (tenant_id, user_id, role)
);
create index on core.memberships (user_id);

create table core.platform_accounts (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references core.tenants(id) on delete cascade,
  platform           core.platform not null,
  external_id        text not null,        -- page id, ig user id, channel id...
  handle             text,
  display_name       text,
  token_secret_id    uuid,                 -- Supabase Vault secret id, never the token
  token_expires_at   timestamptz,
  connection_status  text not null default 'connected'
                     check (connection_status in ('connected', 'expired', 'error', 'disconnected')),
  last_synced_at     timestamptz,
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, platform, external_id)
);

create table core.services (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references core.tenants(id) on delete cascade,
  name           text not null,            -- Brow Restoration, Pico Laser...
  category       text,                     -- brows, laser, injectables...
  list_price     numeric(12,2),
  ghl_service_id text,
  is_active      boolean not null default true,
  unique (tenant_id, id),
  unique (tenant_id, name)
);

-- =============================================================================
-- CONTENT: campaigns, content items, versions, assets, consent, publishing
-- =============================================================================
create table content.campaigns (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references core.tenants(id) on delete cascade,
  name          text not null,
  objective     content.funnel_goal,
  service_id    uuid,
  utm_campaign  text not null,             -- slug used in links
  is_paid       boolean not null default false,
  starts_on     date,
  ends_on       date,
  budget        numeric(12,2),
  created_at    timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, utm_campaign),
  foreign key (tenant_id, service_id) references core.services(tenant_id, id)
);

create table content.topics (
  id         uuid primary key default gen_random_uuid(),
  tenant_id  uuid not null references core.tenants(id) on delete cascade,
  name       text not null,
  unique (tenant_id, id),
  unique (tenant_id, name)
);

-- The original idea ("nội dung gốc").
create table content.content_items (
  id                       uuid primary key default gen_random_uuid(),
  tenant_id                uuid not null references core.tenants(id) on delete cascade,
  code                     text not null,  -- short code, e.g. BR-0142
  title                    text not null,
  service_id               uuid,
  campaign_id              uuid,
  goal                     content.funnel_goal,
  audience                 text,
  key_message              text,
  cta                      text,
  status                   content.content_status not null default 'idea',
  requires_medical_review  boolean not null default false,
  owner_id                 uuid,           -- auth.users.id
  due_on                   date,
  created_by               uuid,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, code),
  foreign key (tenant_id, service_id)  references core.services(tenant_id, id),
  foreign key (tenant_id, campaign_id) references content.campaigns(tenant_id, id)
);
create index on content.content_items (tenant_id, status);
create trigger trg_content_items_updated before update on content.content_items
  for each row execute function core.touch_updated_at();

create table content.content_item_topics (
  tenant_id        uuid not null,
  content_item_id  uuid not null,
  topic_id         uuid not null,
  primary key (tenant_id, content_item_id, topic_id),
  foreign key (tenant_id, content_item_id) references content.content_items(tenant_id, id) on delete cascade,
  foreign key (tenant_id, topic_id)        references content.topics(tenant_id, id) on delete cascade
);

-- One platform-specific version of a content item ("phiên bản").
create table content.content_versions (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null,
  content_item_id  uuid not null,
  platform         core.platform not null,
  label            text not null default 'A',          -- A/B variants on one platform
  language         text not null default 'en' check (language in ('en', 'es', 'vi')),
  caption          text,
  hashtags         text[] not null default '{}',
  destination_url  text,
  tracking_code    text not null,                      -- e.g. BR-0142-IG, used in DMs/calls
  utm_source       text generated always as (core.platform_slug(platform)) stored,
  utm_medium       text not null default 'organic' check (utm_medium in ('organic', 'paid')),
  utm_campaign     text,
  utm_content      text generated always as (lower(tracking_code)) stored,
  status           content.content_status not null default 'producing',
  revision         integer not null default 1,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, tracking_code),
  unique (tenant_id, content_item_id, platform, label, language),
  foreign key (tenant_id, content_item_id) references content.content_items(tenant_id, id) on delete cascade
);
create index on content.content_versions (tenant_id, status);
create trigger trg_content_versions_updated before update on content.content_versions
  for each row execute function core.touch_updated_at();

-- Full link with UTM, built in one place.
create or replace function content.tracked_url(v content.content_versions)
returns text language sql immutable as $$
  select case when v.destination_url is null then null else
    v.destination_url
    || case when position('?' in v.destination_url) > 0 then '&' else '?' end
    || 'utm_source=' || v.utm_source
    || '&utm_medium=' || v.utm_medium
    || coalesce('&utm_campaign=' || v.utm_campaign, '')
    || '&utm_content=' || v.utm_content
  end
$$;

-- Edit history: every change to caption/assets after approval bumps revision.
create table content.version_revisions (
  id           bigint generated always as identity primary key,
  tenant_id    uuid not null,
  version_id   uuid not null,
  revision     integer not null,
  caption      text,
  hashtags     text[],
  asset_ids    uuid[],
  changed_by   uuid,
  changed_at   timestamptz not null default now(),
  unique (tenant_id, version_id, revision),
  foreign key (tenant_id, version_id) references content.content_versions(tenant_id, id) on delete cascade
);

-- Creative attributes confirmed by a person (AI suggestions live in ai.creative_tags).
create table content.creative_attributes (
  tenant_id      uuid not null,
  version_id     uuid not null,
  hook_type      text,          -- question, shock, before_after_reveal, myth...
  hook_text      text,
  format         text,          -- before_after, faq, educational, testimonial, process...
  duration_sec   integer check (duration_sec > 0),
  visual_style   text,          -- closeup, talking_head, broll_heavy...
  cta_type       text,          -- brow_assessment, book_now, dm, none...
  emotion        text,
  confirmed_by   uuid,
  confirmed_at   timestamptz,
  primary key (tenant_id, version_id),
  foreign key (tenant_id, version_id) references content.content_versions(tenant_id, id) on delete cascade
);

-- Signed client consent for likeness / before-after use. Contact id only.
create table content.consents (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references core.tenants(id) on delete cascade,
  ghl_contact_id  text not null,
  signed_on       date not null,
  scope           text[] not null check (scope <@ array['social_organic', 'paid_ads', 'website', 'print']),
  expires_on      date,
  document_path   text not null,   -- storage path of the signed form
  revoked_at      timestamptz,
  created_at      timestamptz not null default now(),
  unique (tenant_id, id)
);

create table content.assets (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references core.tenants(id) on delete cascade,
  kind                      content.asset_kind not null,
  title                     text not null,
  storage_path              text,           -- Supabase Storage
  drive_file_id             text,           -- or Google Drive
  mime_type                 text,
  duration_sec              numeric(8,2),
  service_id                uuid,
  tags                      text[] not null default '{}',
  shows_client              boolean not null default false,  -- face or body of a real client
  consent_id                uuid,
  parent_asset_id           uuid,           -- edited cut of a raw video, etc.
  created_by                uuid,
  created_at                timestamptz not null default now(),
  unique (tenant_id, id),
  check (storage_path is not null or drive_file_id is not null),
  foreign key (tenant_id, service_id)      references core.services(tenant_id, id),
  foreign key (tenant_id, consent_id)      references content.consents(tenant_id, id),
  foreign key (tenant_id, parent_asset_id) references content.assets(tenant_id, id)
);
create index on content.assets using gin (tags);

create table content.version_assets (
  tenant_id   uuid not null,
  version_id  uuid not null,
  asset_id    uuid not null,
  role        text not null default 'main' check (role in ('main', 'thumbnail', 'broll', 'audio')),
  primary key (tenant_id, version_id, asset_id),
  foreign key (tenant_id, version_id) references content.content_versions(tenant_id, id) on delete cascade,
  foreign key (tenant_id, asset_id)   references content.assets(tenant_id, id)
);

-- A scheduled or completed post of a version on one account.
create table content.publications (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null,
  version_id           uuid not null,
  platform_account_id  uuid not null,
  channel              content.publish_channel not null default 'ghl_social_planner',
  scheduled_at         timestamptz not null,
  status               content.publication_status not null default 'scheduled',
  attempts             smallint not null default 0,
  last_error           text,
  external_post_id     text,
  permalink            text,
  published_at         timestamptz,
  created_at           timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, platform_account_id, external_post_id),
  check (status <> 'published' or (published_at is not null and external_post_id is not null)),
  foreign key (tenant_id, version_id)          references content.content_versions(tenant_id, id),
  foreign key (tenant_id, platform_account_id) references core.platform_accounts(tenant_id, id)
);
create index on content.publications (tenant_id, scheduled_at);

-- =============================================================================
-- RAW: API payloads exactly as received
-- =============================================================================
create table raw.sync_runs (
  id           bigint generated always as identity primary key,
  tenant_id    uuid not null references core.tenants(id) on delete cascade,
  source       text not null,     -- meta_graph, tiktok, youtube, threads, ghl, ga4...
  workflow     text,              -- n8n workflow name or id
  started_at   timestamptz not null default now(),
  finished_at  timestamptz,
  status       text not null default 'running' check (status in ('running', 'ok', 'partial', 'error')),
  records_in   integer,
  error        text
);
create index on raw.sync_runs (tenant_id, source, started_at desc);

create table raw.api_payloads (
  id           bigint generated always as identity primary key,
  tenant_id    uuid not null references core.tenants(id) on delete cascade,
  sync_run_id  bigint references raw.sync_runs(id),
  source       text not null,
  endpoint     text not null,
  external_id  text,
  fetched_at   timestamptz not null default now(),
  payload      jsonb not null
);
create index on raw.api_payloads (tenant_id, source, external_id, fetched_at desc);

-- =============================================================================
-- METRICS: one definition per metric, snapshots per sync
-- =============================================================================
create table metrics.metric_definitions (
  key                     text primary key,        -- global, shared by all tenants
  name                    text not null,
  funnel_stage            text not null check (funnel_stage in
                            ('operations', 'awareness', 'engagement', 'consideration', 'conversion', 'revenue')),
  unit                    text not null check (unit in ('count', 'ratio', 'seconds', 'usd')),
  formula                 text not null,
  sum_across_platforms    boolean not null,
  description             text
);

-- How each platform's own field maps to our metric, how its definition differs,
-- and from when. A platform that changes a definition gets a new row with a new
-- effective_from (e.g. Instagram impressions -> views on 2025-04-21, YouTube
-- counting co-views from 2026-11-16), so reports can flag comparisons across it.
create table metrics.platform_metric_mappings (
  platform        core.platform not null,
  metric_key      text not null references metrics.metric_definitions(key),
  effective_from  date not null default '2000-01-01',
  source_field    text not null,
  definition_note text,
  primary key (platform, metric_key, effective_from)
);

create table metrics.post_snapshots (
  id                     bigint generated always as identity primary key,
  tenant_id              uuid not null,
  publication_id         uuid not null,
  captured_at            timestamptz not null,
  post_age_hours         numeric(8,2) not null,   -- captured_at - published_at
  views                  bigint,
  reach                  bigint,
  impressions            bigint,
  likes                  bigint,
  comments               bigint,
  shares                 bigint,
  saves                  bigint,
  watch_time_sec         numeric(14,2),
  avg_view_duration_sec  numeric(10,2),
  profile_visits         bigint,
  link_clicks            bigint,
  follows                bigint,
  raw_payload_id         bigint references raw.api_payloads(id),
  unique (tenant_id, publication_id, captured_at),
  foreign key (tenant_id, publication_id) references content.publications(tenant_id, id) on delete cascade
);
create index on metrics.post_snapshots (tenant_id, publication_id, post_age_hours);

create table metrics.account_daily (
  tenant_id            uuid not null,
  platform_account_id  uuid not null,
  metric_date          date not null,       -- tenant-local date
  followers            bigint,
  follower_delta       bigint,
  reach                bigint,
  impressions          bigint,
  profile_visits       bigint,
  website_clicks       bigint,
  raw_payload_id       bigint references raw.api_payloads(id),
  primary key (tenant_id, platform_account_id, metric_date),
  foreign key (tenant_id, platform_account_id) references core.platform_accounts(tenant_id, id) on delete cascade
);

create table metrics.web_daily (
  tenant_id     uuid not null references core.tenants(id) on delete cascade,
  metric_date   date not null,
  utm_source    text not null default '(none)',
  utm_medium    text not null default '(none)',
  utm_campaign  text not null default '(none)',
  utm_content   text not null default '(none)',
  sessions      bigint,
  users         bigint,
  conversions   bigint,
  primary key (tenant_id, metric_date, utm_source, utm_medium, utm_campaign, utm_content)
);

-- =============================================================================
-- CRM: leads, touchpoints, appointments, transactions, costs, attribution
-- =============================================================================
create table crm.leads (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references core.tenants(id) on delete cascade,
  ghl_contact_id        text not null,
  created_at_source     timestamptz not null,       -- when GHL created the contact
  service_interest_id   uuid,
  lifecycle_stage       text,                        -- GHL pipeline stage name
  is_qualified          boolean not null default false,
  qualified_at          timestamptz,
  attribution_method    crm.attribution_method not null default 'unknown',
  source_platform       core.platform,
  source_version_id     uuid,
  source_campaign_id    uuid,
  self_reported_source  text,                        -- "Bạn biết MOI qua đâu?"
  is_returning_client   boolean not null default false,
  updated_at            timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, ghl_contact_id),
  check (not is_qualified or qualified_at is not null),
  foreign key (tenant_id, service_interest_id) references core.services(tenant_id, id),
  foreign key (tenant_id, source_version_id)   references content.content_versions(tenant_id, id),
  foreign key (tenant_id, source_campaign_id)  references content.campaigns(tenant_id, id)
);
create index on crm.leads (tenant_id, created_at_source);
create trigger trg_leads_updated before update on crm.leads
  for each row execute function core.touch_updated_at();

create table crm.touchpoints (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null,
  lead_id         uuid not null,
  occurred_at     timestamptz not null,
  touch_type      text not null check (touch_type in
                    ('link_click', 'form_submit', 'dm', 'call', 'ad_click', 'walk_in', 'self_reported')),
  platform        core.platform,
  version_id      uuid,
  campaign_id     uuid,
  utm_source      text,
  utm_medium      text,
  utm_campaign    text,
  utm_content     text,
  external_id     text,            -- GHL event id, for idempotent upserts
  unique (tenant_id, id),
  unique (tenant_id, external_id),
  foreign key (tenant_id, lead_id)     references crm.leads(tenant_id, id) on delete cascade,
  foreign key (tenant_id, version_id)  references content.content_versions(tenant_id, id),
  foreign key (tenant_id, campaign_id) references content.campaigns(tenant_id, id)
);
create index on crm.touchpoints (tenant_id, lead_id, occurred_at);

create table crm.appointments (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null,
  ghl_appointment_id  text not null,
  lead_id             uuid not null,
  service_id          uuid,
  booked_at           timestamptz not null,
  scheduled_for       timestamptz not null,
  status              crm.appointment_status not null default 'booked',
  updated_at          timestamptz not null default now(),
  unique (tenant_id, id),
  unique (tenant_id, ghl_appointment_id),
  foreign key (tenant_id, lead_id)    references crm.leads(tenant_id, id) on delete cascade,
  foreign key (tenant_id, service_id) references core.services(tenant_id, id)
);
create index on crm.appointments (tenant_id, booked_at);
create trigger trg_appointments_updated before update on crm.appointments
  for each row execute function core.touch_updated_at();

create table crm.transactions (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null,
  source          text not null check (source in ('ghl', 'pos', 'manual')),
  external_id     text not null,
  lead_id         uuid,
  appointment_id  uuid,
  service_id      uuid,
  amount          numeric(12,2) not null,   -- negative for refunds
  currency        char(3) not null default 'USD',
  occurred_at     timestamptz not null,
  unique (tenant_id, id),
  unique (tenant_id, source, external_id),
  foreign key (tenant_id, lead_id)        references crm.leads(tenant_id, id),
  foreign key (tenant_id, appointment_id) references crm.appointments(tenant_id, id),
  foreign key (tenant_id, service_id)     references core.services(tenant_id, id)
);
create index on crm.transactions (tenant_id, occurred_at);

create table crm.marketing_costs (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null references core.tenants(id) on delete cascade,
  cost_date        date not null,
  cost_type        text not null check (cost_type in ('ad_spend', 'production', 'tool', 'agency', 'other')),
  platform         core.platform,
  campaign_id      uuid,
  content_item_id  uuid,
  amount           numeric(12,2) not null check (amount >= 0),
  source           text not null default 'manual' check (source in ('manual', 'meta_ads', 'tiktok_ads', 'google_ads')),
  external_id      text,
  note             text,
  unique (tenant_id, source, external_id),
  foreign key (tenant_id, campaign_id)     references content.campaigns(tenant_id, id),
  foreign key (tenant_id, content_item_id) references content.content_items(tenant_id, id)
);
create index on crm.marketing_costs (tenant_id, cost_date);

-- Credit of each lead split over its touchpoints, per model. Rebuilt by
-- crm.rebuild_attribution(); never edited by hand.
create table crm.attribution_credits (
  tenant_id      uuid not null,
  model          crm.attribution_model not null,
  lead_id        uuid not null,
  touchpoint_id  uuid not null,
  credit         numeric(6,5) not null check (credit > 0 and credit <= 1),
  primary key (tenant_id, model, lead_id, touchpoint_id),
  foreign key (tenant_id, lead_id)       references crm.leads(tenant_id, id) on delete cascade,
  foreign key (tenant_id, touchpoint_id) references crm.touchpoints(tenant_id, id) on delete cascade
);

-- =============================================================================
-- GOVERNANCE: approvals, compliance, audit
-- =============================================================================
create table governance.approvals (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null,
  version_id     uuid not null,
  revision       integer not null,           -- approval is for one revision only
  approval_type  governance.approval_type not null,
  decision       governance.decision not null default 'pending',
  requested_at   timestamptz not null default now(),
  decided_by     uuid,
  decided_at     timestamptz,
  reason         text,
  unique (tenant_id, version_id, revision, approval_type),
  check (decision = 'pending' or (decided_by is not null and decided_at is not null)),
  check (decision <> 'rejected' or coalesce(length(trim(reason)), 0) > 0),
  foreign key (tenant_id, version_id) references content.content_versions(tenant_id, id) on delete cascade
);
create index on governance.approvals (tenant_id, decision);

-- tenant_id null = industry default rule shared by all medspa tenants.
create table governance.compliance_rules (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid references core.tenants(id) on delete cascade,
  code         text not null,
  description  text not null,
  severity     governance.check_result not null default 'warn',
  instruction  text not null,                 -- what the AI checker looks for
  is_active    boolean not null default true,
  unique nulls not distinct (tenant_id, code)
);

create table governance.compliance_checks (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null,
  version_id  uuid not null,
  revision    integer not null,
  checked_at  timestamptz not null default now(),
  checker     text not null,                  -- model id or 'human'
  result      governance.check_result not null,
  findings    jsonb not null default '[]'::jsonb,  -- [{rule_code, excerpt, suggestion}]
  foreign key (tenant_id, version_id) references content.content_versions(tenant_id, id) on delete cascade
);
create index on governance.compliance_checks (tenant_id, version_id, revision);

create table governance.audit_log (
  id           bigint generated always as identity primary key,
  tenant_id    uuid not null,
  actor_id     uuid,                          -- null = system / service role
  action       text not null,                 -- insert, update, delete, approve, export, view_lead
  entity_type  text not null,
  entity_id    text,
  at           timestamptz not null default now(),
  details      jsonb not null default '{}'::jsonb
);
create index on governance.audit_log (tenant_id, at desc);

-- =============================================================================
-- INTEL (Phase 2): competitors, platform updates, trends, experiments, knowledge
-- =============================================================================
create table intel.competitors (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references core.tenants(id) on delete cascade,
  name            text not null,
  category        text not null check (category in ('direct', 'service', 'content', 'aspirational')),
  website         text,
  location        text,
  key_services    text[] not null default '{}',
  positioning     text,
  segment         text,
  social_handles  jsonb not null default '{}'::jsonb,   -- {"instagram": "@x", ...}
  unique (tenant_id, id),
  unique (tenant_id, name)
);

-- Public data only.
create table intel.competitor_posts (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null,
  competitor_id    uuid not null,
  platform         core.platform not null,
  url              text not null,
  posted_at        timestamptz,
  caption          text,
  format           text,
  topic            text,
  is_promotion     boolean,
  public_views     bigint,
  public_likes     bigint,
  public_comments  bigint,
  captured_at      timestamptz not null default now(),
  capture_method   text not null check (capture_method in ('manual', 'public_api', 'import')),
  unique (tenant_id, url),
  foreign key (tenant_id, competitor_id) references intel.competitors(tenant_id, id) on delete cascade
);

-- Platform news is shared across tenants; its impact is per tenant (ai.update_impacts).
create table intel.platform_updates (
  id             uuid primary key default gen_random_uuid(),
  platform       core.platform not null,
  title          text not null,
  source_url     text not null unique,
  published_on   date not null,
  effective_on   date,
  verification   text not null check (verification in ('official', 'reported', 'unverified')),
  category       text not null check (category in ('policy_direct', 'performance', 'new_feature', 'trend_watch')),
  summary        text not null,
  created_at     timestamptz not null default now()
);

create table intel.trends (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references core.tenants(id) on delete cascade,
  topic        text not null,
  stage        text not null check (stage in ('emerging', 'growing', 'saturated', 'declining')),
  service_id   uuid,
  fit_score    numeric(3,2) check (fit_score between 0 and 1),
  evidence     jsonb not null,
  detected_at  timestamptz not null default now(),
  foreign key (tenant_id, service_id) references core.services(tenant_id, id)
);

create table intel.experiments (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references core.tenants(id) on delete cascade,
  name                text not null,
  hypothesis          text not null,
  variable            text not null check (variable in ('hook', 'thumbnail', 'cta', 'duration', 'format', 'caption', 'post_time')),
  primary_metric_key  text not null references metrics.metric_definitions(key),
  min_sample          integer not null check (min_sample > 0),
  status              text not null default 'draft' check (status in ('draft', 'running', 'concluded', 'cancelled')),
  started_at          timestamptz,
  ended_at            timestamptz,
  conclusion          text,
  unique (tenant_id, id),
  check (status <> 'concluded' or conclusion is not null)
);

create table intel.experiment_variants (
  tenant_id      uuid not null,
  experiment_id  uuid not null,
  label          text not null,
  version_id     uuid not null,
  is_winner      boolean not null default false,
  primary key (tenant_id, experiment_id, label),
  foreign key (tenant_id, experiment_id) references intel.experiments(tenant_id, id) on delete cascade,
  foreign key (tenant_id, version_id)    references content.content_versions(tenant_id, id)
);

-- Knowledge Engine: lessons the AI may cite. Only 'confirmed' rows are cited as fact.
create table intel.knowledge_entries (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references core.tenants(id) on delete cascade,
  statement             text not null,
  scope                 jsonb not null default '{}'::jsonb,  -- {platform, service, goal}
  evidence              jsonb not null,
  sample_size           integer,
  status                text not null default 'hypothesis' check (status in ('hypothesis', 'confirmed', 'retired')),
  source_experiment_id  uuid,
  confirmed_by          uuid,
  confirmed_at          timestamptz,
  created_at            timestamptz not null default now(),
  check (status <> 'confirmed' or confirmed_by is not null),
  foreign key (tenant_id, source_experiment_id) references intel.experiments(tenant_id, id)
);

-- =============================================================================
-- AI: model output. Every row records model, evidence and confidence.
-- =============================================================================
create table ai.creative_tags (
  id           bigint generated always as identity primary key,
  tenant_id    uuid not null,
  version_id   uuid not null,
  attribute    text not null,       -- hook_type, format, emotion...
  value        text not null,
  confidence   numeric(3,2) not null check (confidence between 0 and 1),
  model        text not null,
  created_at   timestamptz not null default now(),
  accepted     boolean,             -- null = not reviewed
  foreign key (tenant_id, version_id) references content.content_versions(tenant_id, id) on delete cascade
);

create table ai.insights (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references core.tenants(id) on delete cascade,
  kind          text not null check (kind in ('anomaly', 'performance', 'opportunity', 'risk', 'competitor', 'platform_update')),
  title         text not null,
  body          text not null,
  evidence      jsonb not null check (jsonb_typeof(evidence) = 'array' and jsonb_array_length(evidence) > 0),
  period_start  date,
  period_end    date,
  sample_size   integer,
  confidence    numeric(3,2) check (confidence between 0 and 1),
  is_hypothesis boolean generated always as (coalesce(sample_size, 0) < 10) stored,
  model         text not null,
  created_at    timestamptz not null default now(),
  unique (tenant_id, id)
);

create table ai.recommendations (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null,
  insight_id     uuid,
  title          text not null,
  action         text not null,
  priority       smallint not null default 2 check (priority between 1 and 3),
  status         text not null default 'new' check (status in ('new', 'done', 'dismissed')),
  status_reason  text,
  owner_id       uuid,
  due_on         date,
  created_at     timestamptz not null default now(),
  resolved_at    timestamptz,
  resolved_by    uuid,
  check (status <> 'dismissed' or status_reason is not null),
  foreign key (tenant_id) references core.tenants(id) on delete cascade,
  foreign key (tenant_id, insight_id) references ai.insights(tenant_id, id)
);
create index on ai.recommendations (tenant_id, status);

create table ai.update_impacts (
  tenant_id           uuid not null references core.tenants(id) on delete cascade,
  platform_update_id  uuid not null references intel.platform_updates(id) on delete cascade,
  impact              text not null,
  recommended_action  text,
  model               text not null,
  created_at          timestamptz not null default now(),
  primary key (tenant_id, platform_update_id)
);

create table ai.briefings (
  tenant_id      uuid not null references core.tenants(id) on delete cascade,
  briefing_date  date not null,          -- tenant-local date the briefing covers
  body_md        text not null,
  payload        jsonb not null,         -- numbers the briefing was written from
  model          text not null,
  created_at     timestamptz not null default now(),
  delivered_at   timestamptz,
  channel        text check (channel in ('app', 'telegram', 'email')),
  primary key (tenant_id, briefing_date)
);

-- Phase 4 frame: forecasts are a separate layer, never mixed with actuals.
create table ai.forecasts (
  id           bigint generated always as identity primary key,
  tenant_id    uuid not null references core.tenants(id) on delete cascade,
  metric_key   text not null references metrics.metric_definitions(key),
  target_date  date not null,
  scope        jsonb not null default '{}'::jsonb,
  value        numeric not null,
  low          numeric,
  high         numeric,
  model        text not null,
  created_at   timestamptz not null default now()
);

-- =============================================================================
-- Business rules enforced in the database
-- =============================================================================

-- A version cannot become 'approved' unless:
--   * a marketing approval exists for its current revision,
--   * a medical approval exists too when the content item requires one,
--   * no compliance check on this revision returned 'block',
--   * every asset that shows a client has a valid consent covering social use.
create or replace function content.enforce_approval_rules() returns trigger
language plpgsql as $$
declare
  needs_medical boolean;
  missing text;
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    select requires_medical_review into needs_medical
      from content.content_items where tenant_id = new.tenant_id and id = new.content_item_id;

    if not exists (select 1 from governance.approvals a
                   where a.tenant_id = new.tenant_id and a.version_id = new.id
                     and a.revision = new.revision and a.approval_type = 'marketing'
                     and a.decision = 'approved') then
      raise exception 'Version % rev % has no marketing approval', new.tracking_code, new.revision;
    end if;

    if needs_medical and not exists (select 1 from governance.approvals a
                   where a.tenant_id = new.tenant_id and a.version_id = new.id
                     and a.revision = new.revision and a.approval_type = 'medical'
                     and a.decision = 'approved') then
      raise exception 'Version % rev % needs medical approval', new.tracking_code, new.revision;
    end if;

    if exists (select 1 from governance.compliance_checks c
               where c.tenant_id = new.tenant_id and c.version_id = new.id
                 and c.revision = new.revision and c.result = 'block') then
      raise exception 'Version % rev % has a blocking compliance finding', new.tracking_code, new.revision;
    end if;

    select string_agg(a.title, ', ') into missing
      from content.version_assets va
      join content.assets a on a.tenant_id = va.tenant_id and a.id = va.asset_id
      left join content.consents c on c.tenant_id = a.tenant_id and c.id = a.consent_id
     where va.tenant_id = new.tenant_id and va.version_id = new.id
       and (a.shows_client or a.kind = 'before_after')
       and (c.id is null or c.revoked_at is not null
            or (c.expires_on is not null and c.expires_on < current_date)
            or not ('social_organic' = any(c.scope)
                    or (new.utm_medium = 'paid' and 'paid_ads' = any(c.scope))));
    if missing is not null then
      raise exception 'Assets without valid consent: %', missing;
    end if;
  end if;
  return new;
end $$;

create trigger trg_versions_approval_rules before update of status on content.content_versions
  for each row execute function content.enforce_approval_rules();

-- Editing caption or hashtags of an approved/scheduled version sends it back to review
-- and records the old text in version_revisions.
create or replace function content.version_edit_resets_review() returns trigger
language plpgsql as $$
begin
  if (new.caption is distinct from old.caption or new.hashtags is distinct from old.hashtags) then
    insert into content.version_revisions (tenant_id, version_id, revision, caption, hashtags, changed_by)
    values (old.tenant_id, old.id, old.revision, old.caption, old.hashtags,
            nullif(current_setting('request.jwt.claim.sub', true), '')::uuid)
    on conflict (tenant_id, version_id, revision) do nothing;
    new.revision := old.revision + 1;
    if old.status in ('approved', 'scheduled') then
      new.status := 'review';
    end if;
  end if;
  return new;
end $$;

create trigger trg_versions_edit_resets_review before update of caption, hashtags on content.content_versions
  for each row execute function content.version_edit_resets_review();

-- Audit trail for the tables the PRD names. Append-only.
create or replace function governance.audit_row() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  rec jsonb := to_jsonb(coalesce(new, old));
begin
  insert into governance.audit_log (tenant_id, actor_id, action, entity_type, entity_id, details)
  values ((rec->>'tenant_id')::uuid,
          nullif(current_setting('request.jwt.claim.sub', true), '')::uuid,
          lower(tg_op), tg_table_schema || '.' || tg_table_name, rec->>'id',
          case when tg_op = 'UPDATE'
               then jsonb_build_object('status_from', to_jsonb(old)->'status', 'status_to', to_jsonb(new)->'status',
                                       'decision', to_jsonb(new)->'decision')
               else '{}'::jsonb end);
  return coalesce(new, old);
end $$;

create trigger trg_audit_versions     after insert or update or delete on content.content_versions
  for each row execute function governance.audit_row();
create trigger trg_audit_approvals    after insert or update or delete on governance.approvals
  for each row execute function governance.audit_row();
create trigger trg_audit_publications after insert or update or delete on content.publications
  for each row execute function governance.audit_row();
create trigger trg_audit_consents     after insert or update or delete on content.consents
  for each row execute function governance.audit_row();
create trigger trg_audit_memberships  after insert or update or delete on core.memberships
  for each row execute function governance.audit_row();

create or replace function governance.audit_log_is_append_only() returns trigger
language plpgsql as $$
begin
  raise exception 'audit_log is append-only';
end $$;
create trigger trg_audit_log_append_only before update or delete on governance.audit_log
  for each row execute function governance.audit_log_is_append_only();

-- =============================================================================
-- SQL METRIC ENGINE
-- =============================================================================

-- Tenant-local report date.
create or replace function core.local_date(p_tenant uuid, p_ts timestamptz)
returns date language sql stable as $$
  select (p_ts at time zone t.timezone)::date from core.tenants t where t.id = p_tenant
$$;

-- Metrics of each publication at the same post age (24h, 7d, 30d): the first
-- snapshot taken at or after that age. Lets posts of different ages be compared.
create or replace view metrics.v_post_at_age with (security_invoker = true) as
select p.tenant_id, p.id as publication_id, p.version_id, v.content_item_id, v.platform,
       ages.age_label, s.captured_at, s.post_age_hours,
       s.views, s.reach, s.impressions, s.likes, s.comments, s.shares, s.saves,
       s.avg_view_duration_sec, s.profile_visits, s.link_clicks, s.follows,
       case when s.reach > 0
            then (coalesce(s.likes, 0) + coalesce(s.comments, 0) + coalesce(s.shares, 0) + coalesce(s.saves, 0))::numeric / s.reach
       end as engagement_rate,
       case when ca.duration_sec > 0 and s.avg_view_duration_sec is not null
            then least(s.avg_view_duration_sec / ca.duration_sec, 1)
       end as retention_ratio
from content.publications p
join content.content_versions v on v.tenant_id = p.tenant_id and v.id = p.version_id
left join content.creative_attributes ca on ca.tenant_id = v.tenant_id and ca.version_id = v.id
cross join (values ('24h', 24), ('7d', 168), ('30d', 720)) as ages(age_label, hours)
join lateral (
  select * from metrics.post_snapshots s
   where s.tenant_id = p.tenant_id and s.publication_id = p.id and s.post_age_hours >= ages.hours
   order by s.post_age_hours
   limit 1
) s on true
where p.status = 'published';

-- Latest numbers per publication.
create or replace view metrics.v_post_latest with (security_invoker = true) as
select distinct on (s.tenant_id, s.publication_id)
       s.tenant_id, s.publication_id, p.version_id, p.published_at, s.captured_at, s.post_age_hours,
       s.views, s.reach, s.likes, s.comments, s.shares, s.saves, s.profile_visits, s.link_clicks
from metrics.post_snapshots s
join content.publications p on p.tenant_id = s.tenant_id and p.id = s.publication_id
order by s.tenant_id, s.publication_id, s.captured_at desc;

-- Lead -> booking -> show -> revenue per tenant-local day and source.
create or replace view crm.v_funnel_daily with (security_invoker = true) as
with l as (
  select tenant_id, core.local_date(tenant_id, created_at_source) as d,
         coalesce(source_platform::text, 'unknown') as platform, source_campaign_id as campaign_id,
         count(*) as leads,
         count(*) filter (where is_qualified) as qualified_leads,
         count(*) filter (where attribution_method = 'unknown') as unattributed_leads
    from crm.leads group by 1, 2, 3, 4
), a as (
  select ap.tenant_id, core.local_date(ap.tenant_id, ap.booked_at) as d,
         coalesce(le.source_platform::text, 'unknown') as platform, le.source_campaign_id as campaign_id,
         count(*) filter (where ap.status <> 'cancelled') as bookings,
         count(*) filter (where ap.status = 'showed') as shows
    from crm.appointments ap
    join crm.leads le on le.tenant_id = ap.tenant_id and le.id = ap.lead_id
   group by 1, 2, 3, 4
), r as (
  select t.tenant_id, core.local_date(t.tenant_id, t.occurred_at) as d,
         coalesce(le.source_platform::text, 'unknown') as platform, le.source_campaign_id as campaign_id,
         sum(t.amount) as revenue
    from crm.transactions t
    left join crm.leads le on le.tenant_id = t.tenant_id and le.id = t.lead_id
   group by 1, 2, 3, 4
)
select coalesce(l.tenant_id, a.tenant_id, r.tenant_id) as tenant_id,
       coalesce(l.d, a.d, r.d) as report_date,
       coalesce(l.platform, a.platform, r.platform) as platform,
       coalesce(l.campaign_id, a.campaign_id, r.campaign_id) as campaign_id,
       coalesce(l.leads, 0) as leads,
       coalesce(l.qualified_leads, 0) as qualified_leads,
       coalesce(l.unattributed_leads, 0) as unattributed_leads,
       coalesce(a.bookings, 0) as bookings,
       coalesce(a.shows, 0) as shows,
       coalesce(r.revenue, 0) as revenue
from l
full join a on a.tenant_id = l.tenant_id and a.d = l.d and a.platform = l.platform
           and a.campaign_id is not distinct from l.campaign_id
full join r on r.tenant_id = coalesce(l.tenant_id, a.tenant_id) and r.d = coalesce(l.d, a.d)
           and r.platform = coalesce(l.platform, a.platform)
           and r.campaign_id is not distinct from coalesce(l.campaign_id, a.campaign_id);

-- Rebuild first-touch, last-touch and linear credits for one tenant.
create or replace function crm.rebuild_attribution(p_tenant uuid)
returns integer language plpgsql as $$
declare n integer;
begin
  delete from crm.attribution_credits where tenant_id = p_tenant;

  insert into crm.attribution_credits (tenant_id, model, lead_id, touchpoint_id, credit)
  select tenant_id, m.model, lead_id, id,
         case m.model
           when 'linear' then round(1.0 / cnt, 5)
           else 1 end
    from (select tp.*, count(*) over w as cnt,
                 row_number() over (w order by occurred_at, id) as rn_first,
                 row_number() over (w order by occurred_at desc, id desc) as rn_last
            from crm.touchpoints tp
           where tp.tenant_id = p_tenant
          window w as (partition by tenant_id, lead_id)) x
    cross join (values ('first_touch'::crm.attribution_model),
                       ('last_touch'::crm.attribution_model),
                       ('linear'::crm.attribution_model)) m(model)
   where m.model = 'linear'
      or (m.model = 'first_touch' and rn_first = 1)
      or (m.model = 'last_touch' and rn_last = 1);

  get diagnostics n = row_count;
  return n;
end $$;

-- Executive Dashboard KPIs for a tenant-local date range, with the previous
-- period of equal length. Platform-level KPIs that must not be summed across
-- platforms are returned per platform; the rest once with platform = 'all'.
create or replace function metrics.kpi_summary(p_tenant uuid, p_from date, p_to date)
returns table (metric_key text, platform text, current_value numeric, previous_value numeric, change_ratio numeric)
language sql stable security invoker as $$
with periods as (
  select 'current' as period, p_from as d0, p_to as d1
  union all
  select 'previous', p_from - (p_to - p_from + 1), p_from - 1
),
content_output as (
  select pr.period, 'all'::text as platform, count(*)::numeric as v
    from periods pr
    join content.publications p on p.tenant_id = p_tenant and p.status = 'published'
     and core.local_date(p_tenant, p.published_at) between pr.d0 and pr.d1
   group by pr.period
),
reach as (
  select pr.period, pa.platform::text as platform, sum(ad.reach)::numeric as v
    from periods pr
    join metrics.account_daily ad on ad.tenant_id = p_tenant and ad.metric_date between pr.d0 and pr.d1
    join core.platform_accounts pa on pa.tenant_id = ad.tenant_id and pa.id = ad.platform_account_id
   group by pr.period, pa.platform
),
followers as (
  select pr.period, pa.platform::text as platform, sum(ad.follower_delta)::numeric as v
    from periods pr
    join metrics.account_daily ad on ad.tenant_id = p_tenant and ad.metric_date between pr.d0 and pr.d1
    join core.platform_accounts pa on pa.tenant_id = ad.tenant_id and pa.id = ad.platform_account_id
   group by pr.period, pa.platform
),
engagement as (
  select pr.period, v.platform::text as platform, avg(v.engagement_rate) as v
    from periods pr
    join metrics.v_post_at_age v on v.tenant_id = p_tenant and v.age_label = '7d'
    join content.publications p on p.tenant_id = v.tenant_id and p.id = v.publication_id
     and core.local_date(p_tenant, p.published_at) between pr.d0 and pr.d1
   group by pr.period, v.platform
),
retention as (
  select pr.period, v.platform::text as platform, avg(v.retention_ratio) as v
    from periods pr
    join metrics.v_post_at_age v on v.tenant_id = p_tenant and v.age_label = '7d'
    join content.publications p on p.tenant_id = v.tenant_id and p.id = v.publication_id
     and core.local_date(p_tenant, p.published_at) between pr.d0 and pr.d1
   group by pr.period, v.platform
),
funnel as (
  select pr.period, sum(f.leads) as leads, sum(f.qualified_leads) as qualified,
         sum(f.bookings) as bookings, sum(f.revenue) as revenue
    from periods pr
    join crm.v_funnel_daily f on f.tenant_id = p_tenant and f.report_date between pr.d0 and pr.d1
   group by pr.period
),
cost as (
  select pr.period, sum(c.amount) as v
    from periods pr
    join crm.marketing_costs c on c.tenant_id = p_tenant and c.cost_date between pr.d0 and pr.d1
   group by pr.period
),
all_rows as (
  select 'content_output' as k, platform, period, v from content_output
  union all select 'organic_reach', platform, period, v from reach
  union all select 'follower_growth', platform, period, v from followers
  union all select 'engagement_rate', platform, period, v from engagement
  union all select 'video_retention', platform, period, v from retention
  union all select 'qualified_leads', 'all', period, qualified from funnel
  union all select 'booking_conversion', 'all', period, bookings / nullif(leads, 0) from funnel
  union all select 'revenue', 'all', period, revenue from funnel
  union all select 'cost_per_booking', 'all', f.period, c.v / nullif(f.bookings, 0)
              from funnel f join cost c using (period)
  union all select 'marketing_roi', 'all', f.period, (f.revenue - c.v) / nullif(c.v, 0)
              from funnel f join cost c using (period)
)
select k, platform,
       max(v) filter (where period = 'current'),
       max(v) filter (where period = 'previous'),
       (max(v) filter (where period = 'current') - max(v) filter (where period = 'previous'))
         / nullif(max(v) filter (where period = 'previous'), 0)
  from all_rows
 group by k, platform
 order by k, platform
$$;

-- =============================================================================
-- ROW-LEVEL SECURITY
-- =============================================================================

-- Role checks read memberships as the definer so policies do not recurse.
create or replace function core.has_role(p_tenant uuid, p_roles core.app_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from core.memberships m
                  where m.tenant_id = p_tenant and m.user_id = auth.uid() and m.role = any(p_roles))
$$;

create or replace function core.is_member(p_tenant uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from core.memberships m
                  where m.tenant_id = p_tenant and m.user_id = auth.uid() and m.role <> 'guest')
$$;

-- Aggregated funnel for viewers and creators, who cannot read crm tables.
create or replace function crm.funnel_summary(p_tenant uuid, p_from date, p_to date)
returns table (platform text, leads bigint, qualified_leads bigint, bookings bigint, shows bigint)
language sql stable security definer set search_path = '' as $$
  select f.platform, sum(f.leads)::bigint, sum(f.qualified_leads)::bigint, sum(f.bookings)::bigint, sum(f.shows)::bigint
    from crm.v_funnel_daily f
   where f.tenant_id = p_tenant and f.report_date between p_from and p_to
     and core.is_member(p_tenant)
   group by f.platform
$$;

do $$
declare
  t text;
  -- Readable by every non-guest member, writable by owner and manager.
  member_read text[] := array[
    'core.platform_accounts', 'core.services',
    'content.campaigns', 'content.topics', 'content.content_item_topics',
    'content.publications', 'content.creative_attributes',
    'metrics.post_snapshots', 'metrics.account_daily', 'metrics.web_daily',
    'governance.compliance_checks',
    'intel.competitors', 'intel.competitor_posts', 'intel.trends',
    'intel.experiments', 'intel.experiment_variants', 'intel.knowledge_entries',
    'ai.creative_tags', 'ai.insights', 'ai.recommendations', 'ai.update_impacts', 'ai.briefings', 'ai.forecasts'];
  -- Lead, revenue and cost: owner and manager only.
  restricted text[] := array[
    'crm.leads', 'crm.touchpoints', 'crm.appointments', 'crm.transactions',
    'crm.marketing_costs', 'crm.attribution_credits', 'raw.sync_runs', 'raw.api_payloads'];
begin
  foreach t in array member_read || restricted || array[
      'core.tenants', 'core.memberships', 'content.content_items', 'content.content_versions',
      'content.version_revisions', 'content.version_assets', 'content.assets', 'content.consents',
      'governance.approvals', 'governance.compliance_rules', 'governance.audit_log'] loop
    execute format('alter table %s enable row level security', t);
  end loop;

  foreach t in array member_read loop
    execute format($p$create policy member_read on %s for select to authenticated
                      using (core.is_member(tenant_id))$p$, t);
    execute format($p$create policy manager_write on %s for all to authenticated
                      using (core.has_role(tenant_id, '{owner,manager}'))
                      with check (core.has_role(tenant_id, '{owner,manager}'))$p$, t);
  end loop;

  foreach t in array restricted loop
    execute format($p$create policy manager_all on %s for all to authenticated
                      using (core.has_role(tenant_id, '{owner,manager}'))
                      with check (core.has_role(tenant_id, '{owner,manager}'))$p$, t);
  end loop;
end $$;

-- Tenants and memberships
create policy tenant_read on core.tenants for select to authenticated
  using (exists (select 1 from core.memberships m where m.tenant_id = id and m.user_id = auth.uid()));
create policy tenant_owner_update on core.tenants for update to authenticated
  using (core.has_role(id, '{owner}')) with check (core.has_role(id, '{owner}'));
create policy membership_read on core.memberships for select to authenticated
  using (user_id = auth.uid() or core.is_member(tenant_id));
create policy membership_owner_write on core.memberships for all to authenticated
  using (core.has_role(tenant_id, '{owner}')) with check (core.has_role(tenant_id, '{owner}'));

-- Content: creators write their own items; guests see only items they own.
create policy items_read on content.content_items for select to authenticated
  using (core.is_member(tenant_id) or owner_id = auth.uid());
create policy items_manager_write on content.content_items for all to authenticated
  using (core.has_role(tenant_id, '{owner,manager}'))
  with check (core.has_role(tenant_id, '{owner,manager}'));
create policy items_creator_insert on content.content_items for insert to authenticated
  with check (core.has_role(tenant_id, '{creator,guest}') and owner_id = auth.uid()
              and status in ('idea', 'planning', 'producing'));
create policy items_creator_update on content.content_items for update to authenticated
  using (core.has_role(tenant_id, '{creator,guest}') and owner_id = auth.uid())
  with check (owner_id = auth.uid() and status in ('idea', 'planning', 'producing', 'review'));

create policy versions_read on content.content_versions for select to authenticated
  using (core.is_member(tenant_id) or exists (
    select 1 from content.content_items i
     where i.tenant_id = content_versions.tenant_id and i.id = content_versions.content_item_id
       and i.owner_id = auth.uid()));
create policy versions_manager_write on content.content_versions for all to authenticated
  using (core.has_role(tenant_id, '{owner,manager}'))
  with check (core.has_role(tenant_id, '{owner,manager}'));
-- Creators edit versions of their own items but can only move them up to 'review'.
create policy versions_creator_write on content.content_versions for all to authenticated
  using (exists (select 1 from content.content_items i
                  where i.tenant_id = content_versions.tenant_id and i.id = content_versions.content_item_id
                    and i.owner_id = auth.uid()))
  with check (status in ('idea', 'planning', 'producing', 'review') and exists (
                select 1 from content.content_items i
                 where i.tenant_id = content_versions.tenant_id and i.id = content_versions.content_item_id
                   and i.owner_id = auth.uid()));

create policy revisions_read on content.version_revisions for select to authenticated
  using (core.is_member(tenant_id));
create policy version_assets_read on content.version_assets for select to authenticated
  using (core.is_member(tenant_id));
create policy version_assets_write on content.version_assets for all to authenticated
  using (core.has_role(tenant_id, '{owner,manager,creator}'))
  with check (core.has_role(tenant_id, '{owner,manager,creator}'));

-- Assets: before/after and client likeness only for owner, manager, medical reviewer
-- and creators (who need them to edit); viewers and guests never see them.
create policy assets_read on content.assets for select to authenticated
  using (case when shows_client or kind = 'before_after'
              then core.has_role(tenant_id, '{owner,manager,medical_reviewer,creator}')
              else core.is_member(tenant_id) or created_by = auth.uid() end);
create policy assets_write on content.assets for all to authenticated
  using (core.has_role(tenant_id, '{owner,manager,creator}'))
  with check (core.has_role(tenant_id, '{owner,manager,creator}'));

create policy consents_read on content.consents for select to authenticated
  using (core.has_role(tenant_id, '{owner,manager,medical_reviewer}'));
create policy consents_write on content.consents for all to authenticated
  using (core.has_role(tenant_id, '{owner,manager}'))
  with check (core.has_role(tenant_id, '{owner,manager}'));

-- Approvals: marketing decisions by owner/manager, medical by owner/medical reviewer.
create policy approvals_read on governance.approvals for select to authenticated
  using (core.is_member(tenant_id));
create policy approvals_request on governance.approvals for insert to authenticated
  with check (core.has_role(tenant_id, '{owner,manager,creator}') and decision = 'pending');
create policy approvals_decide_marketing on governance.approvals for update to authenticated
  using (approval_type = 'marketing' and core.has_role(tenant_id, '{owner,manager}'))
  with check (decided_by = auth.uid());
create policy approvals_decide_medical on governance.approvals for update to authenticated
  using (approval_type = 'medical' and core.has_role(tenant_id, '{owner,medical_reviewer}'))
  with check (decided_by = auth.uid());

create policy rules_read on governance.compliance_rules for select to authenticated
  using (tenant_id is null or core.is_member(tenant_id));
create policy rules_write on governance.compliance_rules for all to authenticated
  using (tenant_id is not null and core.has_role(tenant_id, '{owner}'))
  with check (tenant_id is not null and core.has_role(tenant_id, '{owner}'));

create policy audit_read on governance.audit_log for select to authenticated
  using (core.has_role(tenant_id, '{owner}'));

-- Global reference tables: readable by everyone signed in, written by the service role.
alter table metrics.metric_definitions enable row level security;
alter table metrics.platform_metric_mappings enable row level security;
alter table intel.platform_updates enable row level security;
create policy read_all on metrics.metric_definitions for select to authenticated using (true);
create policy read_all on metrics.platform_metric_mappings for select to authenticated using (true);
create policy read_all on intel.platform_updates for select to authenticated using (true);

grant usage on schema core, content, raw, metrics, crm, governance, intel, ai to authenticated;
grant select, insert, update, delete on all tables in schema core, content, raw, metrics, crm, governance, intel, ai to authenticated;
grant execute on all functions in schema core, content, metrics, crm to authenticated;
revoke update, delete on governance.audit_log from authenticated;

-- Pin search_path on every function (Supabase advisor 0011); bodies are schema-qualified.
alter function core.platform_slug(core.platform) set search_path = '';
alter function core.touch_updated_at() set search_path = '';
alter function core.local_date(uuid, timestamptz) set search_path = '';
alter function content.tracked_url(content.content_versions) set search_path = '';
alter function content.enforce_approval_rules() set search_path = '';
alter function content.version_edit_resets_review() set search_path = '';
alter function governance.audit_log_is_append_only() set search_path = '';
alter function crm.rebuild_attribution(uuid) set search_path = '';
alter function metrics.kpi_summary(uuid, date, date) set search_path = '';

-- n8n writes with the service role (bypasses RLS but still needs privileges).
grant usage on schema core, content, raw, metrics, crm, governance, intel, ai to service_role;
grant all on all tables in schema core, content, raw, metrics, crm, governance, intel, ai to service_role;
grant all on all sequences in schema core, content, raw, metrics, crm, governance, intel, ai to service_role;
grant execute on all functions in schema core, content, metrics, crm, governance to service_role;
grant usage on all sequences in schema core, content, raw, metrics, crm, governance, intel, ai to authenticated;

-- =============================================================================
-- Seed: metric definitions (global)
-- =============================================================================
insert into metrics.metric_definitions (key, name, funnel_stage, unit, formula, sum_across_platforms, description) values
  ('content_output',     'Content Output',     'operations',    'count', 'count(publications published in period)', true,  'Số phiên bản đã đăng'),
  ('organic_reach',      'Organic Reach',      'awareness',     'count', 'sum(account_daily.reach)', false, 'Mỗi nền tảng đếm reach khác nhau; tổng chỉ để tham khảo'),
  ('engagement_rate',    'Engagement Rate',    'engagement',    'ratio', '(likes+comments+shares+saves)/reach at post age 7d', false, null),
  ('video_retention',    'Video Retention',    'engagement',    'ratio', 'avg_view_duration_sec / duration_sec at post age 7d', false, null),
  ('follower_growth',    'Follower Growth',    'engagement',    'count', 'sum(account_daily.follower_delta)', true, null),
  ('qualified_leads',    'Qualified Leads',    'consideration', 'count', 'count(leads where is_qualified)', true, 'Định nghĩa qualified theo stage GHL của tenant'),
  ('booking_conversion', 'Booking Conversion', 'conversion',    'ratio', 'bookings / leads in period', true, null),
  ('cost_per_booking',   'Cost per Booking',   'conversion',    'usd',   'marketing_costs / bookings', true, null),
  ('revenue',            'Revenue',            'revenue',       'usd',   'sum(transactions.amount) in period', true, null),
  ('marketing_roi',      'Marketing ROI',      'revenue',       'ratio', '(revenue - marketing_costs) / marketing_costs', true, null);
