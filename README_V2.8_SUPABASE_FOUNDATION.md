# Nexus Family OS v2.8 — Supabase/PostgreSQL Foundation

This patch intentionally separates local SQLite evolution from production PostgreSQL.

## Safety
- `backend/.env` remains local and ignored.
- Normal PostgreSQL backend startup does NOT execute the old SQLite ALTER TABLE migration block.
- Cloud schema initialization is explicit: `python -m app.cloud_schema`.
- The bootstrap uses SQLAlchemy `create_all`, which creates missing tables but does not drop existing tables.

## Apply
Copy the included `backend` files over the backend on `feature/v2.8-production`.

Keep your existing local `backend/.env`; do not replace it with `.env.example`.

Then:

    cd /d D:\Nexus_Family_OS_v2.7_Product_RC\backend
    python -m venv .venv
    .venv\Scripts\activate
    python -m pip install -r requirements.txt
    python -m app.check_cloud_db

Only after `Connection OK`:

    python -m app.cloud_schema

Then open Supabase -> Table Editor and confirm the Nexus tables exist.

Do not start migration of real family data yet. Authentication migration comes next.
