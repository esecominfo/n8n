# MOI Marketing Intelligence — web app (Sprint 1 shell)

Vite + React + supabase-js. Login with Supabase Auth; roles come from `core.memberships` for tenant `moi`.
The menu shows the pages a person's roles allow; pages of a later phase show greyed with their phase.
RLS in the database is the real guard — the menu only decides what is shown.

## Run

```bash
cp .env.example .env.local
pnpm install --ignore-workspace
pnpm dev          # http://localhost:5173
pnpm test         # menu-by-role rules
pnpm build        # static files in dist/
```

## Needs in Supabase

- `core` under Integrations → Data API → Settings → Exposed schemas (later also `content`, `metrics`).
- A row in `core.memberships` per person and role. Roles: owner, manager, medical_reviewer, creator, viewer, guest.

## Who sees what (phase 1)

| Page | Roles | Phase |
|---|---|---|
| Tổng quan | owner, manager, viewer | 1 |
| Lịch nội dung | owner, manager, creator | 1 |
| Duyệt bài | owner, manager, medical_reviewer, creator | 1 |
| Phễu lead | owner, manager | 1.5 |
| Đề xuất AI | owner, manager | 1.5 |
| Cài đặt | owner | 1 |

The rules live in `src/nav.ts`.
