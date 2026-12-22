-- 003_tables.sql
-- Tables, constraints, indexes, grants. Order matters because of foreign keys.
-- Embedding dimension is 1024. If your embedding model outputs a different size, change BOTH
-- `vector(1024)` here and in 004_functions_triggers_views.sql before running.

SET search_path = app, public;

-- ---------------------------------------------------------------------------
-- Identity
-- ---------------------------------------------------------------------------
CREATE TABLE app.users (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    phone       text NOT NULL UNIQUE CHECK (phone ~ '^\+[1-9][0-9]{7,14}$'),  -- E.164, e.g. +919876543210
    name        text,
    locale      app.locale    NOT NULL DEFAULT 'en',
    role        app.user_role NOT NULL DEFAULT 'citizen',
    created_at  timestamptz   NOT NULL DEFAULT now(),
    updated_at  timestamptz   NOT NULL DEFAULT now()
);
COMMENT ON TABLE app.users IS 'Citizens and partner staff. Phone is the identity in India, not email.';

CREATE TABLE app.partners (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name        text NOT NULL,
    type        app.partner_type NOT NULL,
    district    text,
    state       text,
    seat_limit  integer NOT NULL DEFAULT 1 CHECK (seat_limit > 0),
    active      boolean NOT NULL DEFAULT true,
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE app.partners IS 'B2B2C customers: CSC VLEs, cyber cafes, CAs, HR teams.';

CREATE TABLE app.partner_members (
    partner_id  uuid NOT NULL REFERENCES app.partners(id) ON DELETE CASCADE,
    user_id     uuid NOT NULL REFERENCES app.users(id)    ON DELETE CASCADE,
    role        text NOT NULL DEFAULT 'member' CHECK (role IN ('owner', 'member')),
    created_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (partner_id, user_id)
);

-- ---------------------------------------------------------------------------
-- Taxonomy (data, not code)
-- ---------------------------------------------------------------------------
CREATE TABLE app.rejection_reasons (
    code                 text PRIMARY KEY CHECK (code ~ '^[A-Z][A-Z0-9_]{2,63}$'),
    asset_type           app.asset_type NOT NULL DEFAULT 'epf',
    label_en             text NOT NULL,
    label_hi             text,
    patterns             text[] NOT NULL DEFAULT '{}',   -- case-insensitive regexes applied by services/taxonomy.py
    severity             smallint NOT NULL DEFAULT 3 CHECK (severity BETWEEN 1 AND 5),
    remediation_summary  text,                           -- one-paragraph human summary; detailed steps come from RAG
    active               boolean NOT NULL DEFAULT true,
    created_at           timestamptz NOT NULL DEFAULT now(),
    updated_at           timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE app.rejection_reasons IS 'Closed set of rejection reasons. Patterns are tuned as data; the matching engine lives in Python.';

-- ---------------------------------------------------------------------------
-- Cases and their timeline
-- ---------------------------------------------------------------------------
CREATE TABLE app.cases (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             uuid NOT NULL REFERENCES app.users(id),
    partner_id          uuid REFERENCES app.partners(id),
    asset_type          app.asset_type  NOT NULL DEFAULT 'epf',
    status              app.case_status NOT NULL DEFAULT 'diagnosed',
    tier                app.case_tier   NOT NULL DEFAULT 'free',
    rejection_code      text REFERENCES app.rejection_reasons(code),
    raw_rejection_text  text,
    locale              app.locale NOT NULL DEFAULT 'en',
    graph_thread_id     text UNIQUE,            -- LangGraph thread id; NULL until the graph starts
    resolved_at         timestamptz,
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    -- resolved_at is set exactly when the case is in a terminal state
    CONSTRAINT cases_terminal_consistency
        CHECK ((status IN ('resolved', 'abandoned')) = (resolved_at IS NOT NULL))
);
CREATE INDEX cases_user_id_idx    ON app.cases (user_id);
CREATE INDEX cases_partner_id_idx ON app.cases (partner_id) WHERE partner_id IS NOT NULL;
CREATE INDEX cases_status_idx     ON app.cases (status);
COMMENT ON TABLE app.cases IS 'One stuck-asset problem. Change status only through app.add_case_event().';

CREATE TABLE app.case_events (
    id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    case_id     uuid NOT NULL REFERENCES app.cases(id) ON DELETE RESTRICT,
    kind        text NOT NULL,                      -- e.g. 'classified', 'documents_generated', 'status_changed'
    actor       app.event_actor NOT NULL,
    payload     jsonb NOT NULL DEFAULT '{}'::jsonb, -- classification_method, chunk ids used, token counts, etc.
    created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX case_events_case_id_created_at_idx ON app.case_events (case_id, created_at);
COMMENT ON TABLE app.case_events IS 'Append-only. UPDATE/DELETE are blocked by trigger.';

-- Allowed edges of the case state machine. Seeded in 005; enforced in app.add_case_event().
CREATE TABLE app.case_status_transitions (
    from_status  app.case_status NOT NULL,
    to_status    app.case_status NOT NULL,
    PRIMARY KEY (from_status, to_status),
    CHECK (from_status <> to_status)
);

-- ---------------------------------------------------------------------------
-- Artefacts and money
-- ---------------------------------------------------------------------------
CREATE TABLE app.documents (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    case_id     uuid NOT NULL REFERENCES app.cases(id) ON DELETE RESTRICT,
    kind        app.document_kind NOT NULL,
    blob_path   text NOT NULL,                    -- container/key in Azure Blob; bytes never live in Postgres
    sha256      char(64) CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    size_bytes  bigint CHECK (size_bytes >= 0),
    created_by  uuid REFERENCES app.users(id),     -- NULL when generated by the system
    created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX documents_case_id_idx ON app.documents (case_id);

CREATE TABLE app.payments (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    case_id              uuid NOT NULL REFERENCES app.cases(id),
    user_id              uuid NOT NULL REFERENCES app.users(id),
    amount_paise         integer NOT NULL CHECK (amount_paise > 0),   -- store minor units; never floats for money
    currency             char(3) NOT NULL DEFAULT 'INR',
    provider             text NOT NULL DEFAULT 'razorpay',
    provider_order_id    text NOT NULL UNIQUE,
    provider_payment_id  text UNIQUE,
    status               app.payment_status NOT NULL DEFAULT 'created',
    raw                  jsonb NOT NULL DEFAULT '{}'::jsonb,           -- last webhook body, for disputes
    created_at           timestamptz NOT NULL DEFAULT now(),
    updated_at           timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX payments_case_id_idx ON app.payments (case_id);

-- ---------------------------------------------------------------------------
-- Knowledge corpus for RAG (small, curated, official)
-- ---------------------------------------------------------------------------
CREATE TABLE app.knowledge_sources (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    title           text NOT NULL,
    url             text NOT NULL UNIQUE,
    publisher       text,                          -- 'EPFO', 'RBI', 'IRDAI', 'MCA/IEPFA'
    asset_type      app.asset_type NOT NULL DEFAULT 'epf',
    effective_date  date,
    content_sha256  char(64) CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),  -- detect when the source changes
    fetched_at      timestamptz NOT NULL DEFAULT now(),
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE app.knowledge_chunks (
    id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_id        uuid NOT NULL REFERENCES app.knowledge_sources(id) ON DELETE CASCADE,
    chunk_index      integer NOT NULL CHECK (chunk_index >= 0),
    content          text NOT NULL,
    embedding        vector(1024),                  -- NULL until embedded; dimension must match the model
    rejection_codes  text[] NOT NULL DEFAULT '{}',  -- manual tags so a reason can pull its chunks directly
    metadata         jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at       timestamptz NOT NULL DEFAULT now(),
    UNIQUE (source_id, chunk_index)
);
-- Approximate nearest-neighbour index for cosine distance (<=>).
CREATE INDEX knowledge_chunks_embedding_hnsw_idx
    ON app.knowledge_chunks USING hnsw (embedding vector_cosine_ops);
-- Fast "which chunks are tagged with this rejection code" lookups.
CREATE INDEX knowledge_chunks_rejection_codes_gin_idx
    ON app.knowledge_chunks USING gin (rejection_codes);

-- ---------------------------------------------------------------------------
-- LLM cost ledger
-- ---------------------------------------------------------------------------
CREATE TABLE app.llm_calls (
    id                  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    case_id             uuid REFERENCES app.cases(id),
    node                text NOT NULL,              -- graph node name, e.g. 'classify_rejection'
    model               text NOT NULL,              -- e.g. 'claude-opus-5-5'
    input_tokens        integer NOT NULL DEFAULT 0,
    output_tokens       integer NOT NULL DEFAULT 0,
    cache_read_tokens   integer NOT NULL DEFAULT 0,
    cache_write_tokens  integer NOT NULL DEFAULT 0,
    latency_ms          integer,
    stop_reason         text,
    created_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX llm_calls_case_id_idx ON app.llm_calls (case_id);

-- ---------------------------------------------------------------------------
-- Grants for the API role
-- ---------------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA app TO stuckmoney_api;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA app TO stuckmoney_api;
ALTER DEFAULT PRIVILEGES IN SCHEMA app GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO stuckmoney_api;
ALTER DEFAULT PRIVILEGES IN SCHEMA app GRANT USAGE, SELECT ON SEQUENCES TO stuckmoney_api;

-- Belt and braces: the trigger blocks mutation, and the API role also lacks the privilege.
REVOKE UPDATE, DELETE ON app.case_events FROM stuckmoney_api;
REVOKE UPDATE, DELETE ON app.llm_calls   FROM stuckmoney_api;
