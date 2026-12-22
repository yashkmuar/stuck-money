-- 006_smoke_test.sql
-- Proves the guarantees hold. Everything is rolled back; nothing persists.
-- Expect four "NOTICE:  OK ..." lines and no ERROR.

SET search_path = app, public;

BEGIN;

DO $$
DECLARE
    v_user   uuid;
    v_case   uuid;
    v_event  bigint;
    v_count  integer;
BEGIN
    -- 1. Create a citizen and a case
    INSERT INTO app.users (phone, name, locale)
    VALUES ('+919999999999', 'Smoke Test', 'hi')
    RETURNING id INTO v_user;

    INSERT INTO app.cases (user_id, raw_rejection_text, rejection_code)
    VALUES (v_user, 'Claim rejected: NAME MISMATCH WITH AADHAAR', 'NAME_MISMATCH')
    RETURNING id INTO v_case;

    -- 2. Legal transition works
    v_event := app.add_case_event(v_case, 'classified', 'system', '{"classification_method":"rule"}'::jsonb, NULL);
    v_event := app.add_case_event(v_case, 'documents_requested', 'system', '{}'::jsonb, 'awaiting_documents');

    SELECT count(*) INTO v_count FROM app.case_events WHERE case_id = v_case;
    IF v_count <> 2 THEN
        RAISE EXCEPTION 'expected 2 events, found %', v_count;
    END IF;
    RAISE NOTICE 'OK: legal transition diagnosed -> awaiting_documents recorded (% events)', v_count;

    -- 3. Illegal transition is rejected by the database
    BEGIN
        PERFORM app.add_case_event(v_case, 'bad_jump', 'system', '{}'::jsonb, 'resolved');
        RAISE EXCEPTION 'illegal transition awaiting_documents -> resolved was ALLOWED';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'OK: illegal transition blocked (%)', SQLERRM;
    END;

    -- 4. case_events is append-only
    BEGIN
        UPDATE app.case_events SET kind = 'tampered' WHERE id = v_event;
        RAISE EXCEPTION 'case_events UPDATE was ALLOWED';
    EXCEPTION
        WHEN integrity_constraint_violation THEN
            RAISE NOTICE 'OK: case_events is append-only (%)', SQLERRM;
    END;

    -- 5. Terminal-state consistency: resolved_at is set automatically
    PERFORM app.add_case_event(v_case, 'gave_up', 'user', '{}'::jsonb, 'abandoned');
    IF (SELECT resolved_at FROM app.cases WHERE id = v_case) IS NULL THEN
        RAISE EXCEPTION 'resolved_at not set on terminal state';
    END IF;
    RAISE NOTICE 'OK: terminal state sets resolved_at; summary view row: %',
        (SELECT row_to_json(v) FROM app.v_case_summary v WHERE v.case_id = v_case);
END
$$;

-- 6. Retrieval function compiles and runs (returns zero rows until the corpus is ingested)
SELECT * FROM app.search_knowledge(array_fill(0, ARRAY[1024])::vector, 'epf', 'NAME_MISMATCH', 3);

ROLLBACK;
