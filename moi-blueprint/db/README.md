# MOI Marketing Intelligence Platform — Database

- `schema.sql` — full schema v0.1 for PostgreSQL 15+ / Supabase (Phase 1–3, Phase 4 frame).
- `test/supabase_stub.sql` — stands in for Supabase's `auth` schema and roles on plain Postgres.
- `test/smoke_test.sql` — checks tenant isolation, approval/consent rules, revision reset,
  audit log, metric engine, attribution and row-level security.

Run locally:

```bash
createdb moi
psql -d moi -v ON_ERROR_STOP=1 -f test/supabase_stub.sql -f schema.sql -f test/smoke_test.sql
# ends with: SMOKE TEST PASSED
```

On Supabase, apply `schema.sql` only (skip the stub). The design notes live in the
"MOI Marketing Intelligence Platform — Database Schema" doc.

## Deployed

Applied to the Supabase project `moi-data` on 2026-12-22 as five migrations
(`moi_mi_01` … `moi_mi_05`), next to the check-in app's tables in `public`.
Object counts were checked against a local run of this file, and the
security advisor reports nothing for the new schemas. The tenant row
`slug = 'moi'` exists; memberships are added once staff accounts are created
in Supabase Auth. `test/smoke_test.sql` is for local databases only: it
writes rows, and `governance.audit_log` cannot be cleaned afterwards.

## leadcrm (small lead CRM)

`leadcrm.sql` creates the `leadcrm` schema in moi-data, applied as migration `leadcrm_01_schema`.
It is separate from `public` (check-in app) and `crm` (marketing mirror of GHL).

- Tables: staff, pipeline_stages, sources, services, leads, activities, tasks.
- RLS: only Auth users listed as active in `leadcrm.staff` can read or write; only admins delete leads or manage staff and lookups; activities are append-only.
- Before using it from `supabase-js`, add `leadcrm` under Project Settings → Data API → Exposed schemas, then call `supabase.schema('leadcrm')`.
- Keep treatment or medical details out of this schema.

> **Status (parked):** leadcrm is on hold. It may overlap with another CRM being built separately; decide whether to keep, merge or drop it before building on it. Nothing reads or writes it yet.

## Sprint 2 additions

`studio_calendar.sql` runs after `schema.sql` (migrations `moi_mi_06` … `moi_mi_08`):
`content_versions.planned_at`, auto item codes (`MOI-0001`), auto tracking codes (`MOI-0001-IG`),
the `content.calendar_entries` view, EXECUTE revoked on definer functions, and a fix so editing a
caption through the API can write `version_revisions`. `test/studio_creator_flow.sql` checks the
creator flow under RLS (local databases only).

## Sprint 3 additions

`approvals.sql` (migration `moi_mi_09_approvals`): `content.decide_version` and the `content.review_items`
view. `test/approvals_flow.sql` walks submit → reject with reason → fix → approve under RLS (local only).

`dashboard.sql` (migration `moi_mi_10_dashboard`): `core.dashboard_kpis(p_days)` wraps
`metrics.kpi_summary` for the signed-in owner/manager/viewer, returning every metric definition.
