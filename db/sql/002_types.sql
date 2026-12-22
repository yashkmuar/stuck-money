-- 002_types.sql
-- Enumerated types for small, code-controlled value sets.
-- To add a value later:  ALTER TYPE app.case_status ADD VALUE 'new_value';   (cannot be run inside a transaction block
-- on older versions; on PG18 it can, but the new value cannot be used in the same transaction).

SET search_path = app, public;

CREATE TYPE app.user_role AS ENUM ('citizen', 'partner', 'admin');

CREATE TYPE app.locale AS ENUM ('en', 'hi');

CREATE TYPE app.partner_type AS ENUM ('csc_vle', 'cyber_cafe', 'ca', 'hr', 'other');

-- v1 is EPF only. UDGAM (bank), IEPF (shares), insurance, mutual funds are added here when v2 starts.
CREATE TYPE app.asset_type AS ENUM ('epf');

CREATE TYPE app.case_tier AS ENUM ('free', 'diy', 'assisted');

CREATE TYPE app.case_status AS ENUM (
    'diagnosed',            -- rejection classified, nothing else done
    'awaiting_documents',   -- user must supply/sign documents
    'documents_ready',      -- PDFs generated, ready to file with the authority
    'filed',                -- user confirms re-filing with EPFO/other authority
    'awaiting_authority',   -- clock running on the authority
    'escalated',            -- EPFiGMS / CPGRAMS / Ombudsman raised
    'resolved',             -- money received or claim accepted (terminal)
    'abandoned'             -- user gave up or case invalid (terminal)
);

CREATE TYPE app.event_actor AS ENUM ('system', 'user', 'partner', 'llm');

CREATE TYPE app.document_kind AS ENUM (
    'joint_declaration',
    'kyc_cover_letter',
    'escalation_letter',
    'user_upload',
    'other'
);

CREATE TYPE app.payment_status AS ENUM ('created', 'paid', 'failed', 'refunded');

CREATE TYPE app.classification_method AS ENUM ('rule', 'llm', 'manual');
