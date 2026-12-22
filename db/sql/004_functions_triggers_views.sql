-- 004_functions_triggers_views.sql
-- Only logic that must hold regardless of which code path writes.

SET search_path = app, public;

-- ---------------------------------------------------------------------------
-- 1. updated_at maintenance
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_users_updated_at              BEFORE UPDATE ON app.users              FOR EACH ROW EXECUTE FUNCTION app.set_updated_at();
CREATE TRIGGER trg_partners_updated_at           BEFORE UPDATE ON app.partners           FOR EACH ROW EXECUTE FUNCTION app.set_updated_at();
CREATE TRIGGER trg_rejection_reasons_updated_at  BEFORE UPDATE ON app.rejection_reasons  FOR EACH ROW EXECUTE FUNCTION app.set_updated_at();
CREATE TRIGGER trg_cases_updated_at              BEFORE UPDATE ON app.cases              FOR EACH ROW EXECUTE FUNCTION app.set_updated_at();
CREATE TRIGGER trg_payments_updated_at           BEFORE UPDATE ON app.payments           FOR EACH ROW EXECUTE FUNCTION app.set_updated_at();

-- ---------------------------------------------------------------------------
-- 2. Append-only tables
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.forbid_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'table %.% is append-only (% not allowed)', TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP
        USING ERRCODE = 'integrity_constraint_violation';
END;
$$;

CREATE TRIGGER trg_case_events_append_only
    BEFORE UPDATE OR DELETE ON app.case_events
    FOR EACH ROW EXECUTE FUNCTION app.forbid_mutation();

CREATE TRIGGER trg_llm_calls_append_only
    BEFORE UPDATE OR DELETE ON app.llm_calls
    FOR EACH ROW EXECUTE FUNCTION app.forbid_mutation();

-- ---------------------------------------------------------------------------
-- 3. The one sanctioned way to change a case's status
--    Writes the event and (optionally) moves the status in a single transaction,
--    validating the move against app.case_status_transitions.
--    Returns the new event id.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.add_case_event(
    p_case_id     uuid,
    p_kind        text,
    p_actor       app.event_actor,
    p_payload     jsonb            DEFAULT '{}'::jsonb,
    p_new_status  app.case_status  DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    v_current   app.case_status;
    v_event_id  bigint;
BEGIN
    -- Lock the case row so two concurrent transitions cannot interleave.
    SELECT status INTO v_current
    FROM app.cases
    WHERE id = p_case_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'case % not found', p_case_id USING ERRCODE = 'no_data_found';
    END IF;

    IF p_new_status IS NOT NULL AND p_new_status <> v_current THEN
        IF NOT EXISTS (
            SELECT 1 FROM app.case_status_transitions
            WHERE from_status = v_current AND to_status = p_new_status
        ) THEN
            RAISE EXCEPTION 'illegal status transition % -> % for case %', v_current, p_new_status, p_case_id
                USING ERRCODE = 'check_violation';
        END IF;

        UPDATE app.cases
        SET status      = p_new_status,
            resolved_at = CASE WHEN p_new_status IN ('resolved', 'abandoned') THEN now() ELSE NULL END
        WHERE id = p_case_id;
    END IF;

    INSERT INTO app.case_events (case_id, kind, actor, payload)
    VALUES (
        p_case_id,
        p_kind,
        p_actor,
        p_payload || jsonb_build_object(
            'from_status', v_current::text,
            'to_status',   COALESCE(p_new_status, v_current)::text
        )
    )
    RETURNING id INTO v_event_id;

    RETURN v_event_id;
END;
$$;

COMMENT ON FUNCTION app.add_case_event(uuid, text, app.event_actor, jsonb, app.case_status)
    IS 'Append a timeline event and optionally transition status. Illegal transitions raise check_violation.';

-- ---------------------------------------------------------------------------
-- 4. Retrieval for RAG: chunks tagged with the rejection code first, then nearest neighbours.
--    Ordering by the tag flag prevents HNSW index use; fine for a corpus of a few hundred documents.
--    When the corpus grows, split into two queries (tagged lookup via GIN, then ANN via HNSW) in Python.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.search_knowledge(
    p_embedding       vector(1024),
    p_asset_type      app.asset_type,
    p_rejection_code  text     DEFAULT NULL,
    p_limit           integer  DEFAULT 8
)
RETURNS TABLE (
    chunk_id   bigint,
    source_id  uuid,
    title      text,
    url        text,
    content    text,
    tagged     boolean,
    distance   real
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        c.id,
        s.id,
        s.title,
        s.url,
        c.content,
        (p_rejection_code IS NOT NULL AND p_rejection_code = ANY (c.rejection_codes)) AS tagged,
        (c.embedding <=> p_embedding)::real                                           AS distance
    FROM app.knowledge_chunks c
    JOIN app.knowledge_sources s ON s.id = c.source_id
    WHERE s.asset_type = p_asset_type
      AND c.embedding IS NOT NULL
    ORDER BY tagged DESC, distance ASC
    LIMIT p_limit;
$$;

-- ---------------------------------------------------------------------------
-- 5. Read model for case lists (citizen "my cases" and partner queue)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW app.v_case_summary AS
SELECT
    c.id                       AS case_id,
    c.status,
    c.tier,
    c.asset_type,
    c.rejection_code,
    r.label_en,
    r.label_hi,
    c.user_id,
    u.phone,
    u.name                     AS user_name,
    u.locale,
    c.partner_id,
    p.name                     AS partner_name,
    c.created_at,
    c.updated_at,
    c.resolved_at,
    (SELECT max(e.created_at) FROM app.case_events e WHERE e.case_id = c.id) AS last_event_at,
    (SELECT count(*)          FROM app.documents   d WHERE d.case_id = c.id) AS document_count,
    EXISTS (SELECT 1 FROM app.payments pay WHERE pay.case_id = c.id AND pay.status = 'paid') AS is_paid
FROM app.cases c
JOIN app.users u              ON u.id = c.user_id
LEFT JOIN app.rejection_reasons r ON r.code = c.rejection_code
LEFT JOIN app.partners p      ON p.id = c.partner_id;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA app TO stuckmoney_api;
ALTER DEFAULT PRIVILEGES IN SCHEMA app GRANT EXECUTE ON FUNCTIONS TO stuckmoney_api;
GRANT SELECT ON app.v_case_summary TO stuckmoney_api;
