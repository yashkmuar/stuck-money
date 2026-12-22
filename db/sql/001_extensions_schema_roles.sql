-- 001_extensions_schema_roles.sql
-- Run as the Azure admin login, connected to database `stuckmoney`.
-- Prerequisite: in the Azure portal, Server parameters -> azure.extensions -> tick VECTOR -> Save.


-- Vector similarity search for the RAG corpus.
CREATE EXTENSION IF NOT EXISTS vector;

-- Application schema. Everything we own lives here, nothing in `public`.
CREATE SCHEMA IF NOT EXISTS app;

-- LangGraph's Postgres checkpointer creates its own tables when the app calls setup().
-- Give it a schema of its own so it never collides with ours and is easy to drop/recreate.
CREATE SCHEMA IF NOT EXISTS lg;

-- Least-privilege role for the API. The admin login is for migrations only.
-- Replace the password before running. Rotate it if it ever lands in a chat or a log.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'stuckmoney_api') THEN
        CREATE ROLE stuckmoney_api LOGIN PASSWORD 'CHANGE_ME_STRONG_PASSWORD';
    END IF;
END
$$;

GRANT CONNECT ON DATABASE stuckmoney TO stuckmoney_api;
GRANT USAGE  ON SCHEMA app TO stuckmoney_api;
GRANT USAGE, CREATE ON SCHEMA lg TO stuckmoney_api;   -- CREATE: checkpointer setup() makes tables here

-- Unqualified names resolve to app first, then lg, then public.
ALTER ROLE stuckmoney_api SET search_path = app, lg, public;

COMMENT ON SCHEMA app IS 'Stuck-money application tables, functions and views';
COMMENT ON SCHEMA lg  IS 'LangGraph checkpointer tables (managed by the library, do not migrate by hand)';
