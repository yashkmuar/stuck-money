# Database setup — Azure Database for PostgreSQL Flexible Server

## 0. Before you run anything (portal steps)

1. **Region.** Your server is in *Canada Central*. For an India-only product, prefer **Central India** (Pune) or **South India** (Chennai): lower latency for every user and partner, and simpler posture under the DPDP Act. The B1ms price is in the same range. If the deployment just finished, deleting and recreating costs you ten minutes now versus a migration later.
2. **Allow the vector extension.** Server → *Settings → Server parameters* → search `azure.extensions` → tick **VECTOR** → Save. No restart needed. Until this is done, `CREATE EXTENSION vector` fails with "extension not allow-listed".
3. **Networking.** Public access + one firewall rule for your current IP is fine for development. Keep "Allow public access from any Azure service" set to **No**. Always connect with `sslmode=require`.
4. **Create the application database.** The server ships with `postgres`; do not build in it.

## 1. Connect and create the database

```
psql "host=<server-name>.postgres.database.azure.com port=5432 dbname=postgres user=<admin-login> sslmode=require"
```

Inside psql:

```
CREATE DATABASE stuckmoney;
\c stuckmoney
```

## 2. Run the scripts in order

From this folder, inside psql connected to `stuckmoney`:

```
\i sql/001_extensions_schema_roles.sql
\i sql/002_types.sql
\i sql/003_tables.sql
\i sql/004_functions_triggers_views.sql
\i sql/005_seed.sql
\i sql/006_smoke_test.sql
```

Or from PowerShell, one file at a time:

```
psql "host=... dbname=stuckmoney user=<admin-login> sslmode=require" -v ON_ERROR_STOP=1 -f sql/001_extensions_schema_roles.sql
```

`006_smoke_test.sql` writes nothing permanent — it runs inside a transaction and rolls back. You should see four `NOTICE: OK ...` lines.

Before running 001, open it and replace `CHANGE_ME_STRONG_PASSWORD`.

## 3. Connection strings for the app (put in `.env`, never in git)

- API (least privilege):
  `postgresql+psycopg://stuckmoney_api:<password>@<server>.postgres.database.azure.com:5432/stuckmoney?sslmode=require`
- LangGraph checkpointer (same role, schema `lg`):
  `postgresql://stuckmoney_api:<password>@<server>.postgres.database.azure.com:5432/stuckmoney?sslmode=require&options=-csearch_path%3Dlg`
- Migrations only: the admin login.

## 4. How this fits Alembic later

These SQL files are the **baseline**. When you set up Alembic in `backend/`, make the first revision execute these files verbatim (read the file, `op.execute(...)`) and stamp the database. Every schema change after that is an Alembic revision written by you. Never edit these files after they have run on a real database — add a new migration.

## 5. Things that will bite you on Azure specifically

- The admin login is **not** a superuser. It can create allow-listed extensions, roles and schemas; it cannot load arbitrary extensions.
- `gen_random_uuid()` is built in (PG13+); you do not need `uuid-ossp` or `pgcrypto`.
- B1ms has 2 GiB RAM. Building an HNSW index on a few thousand chunks is fine; do not ingest hundreds of thousands on this tier.
- Burstable tiers accumulate CPU credits; a long ingestion run can exhaust them and crawl. Ingest in batches.
- Backups are 7 days by default. Enough for development; raise it before you hold real users' data.
