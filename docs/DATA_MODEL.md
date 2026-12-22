# Data Model — Stuck-Money Recovery Copilot

Scripts live in `db/sql/` and run in numeric order. This document explains *what* and *why*; the scripts are the *how*.

---

## 1. Entity-relationship diagram

```mermaid
erDiagram
    users ||--o{ cases : "opens"
    users ||--o{ partner_members : "belongs to"
    partners ||--o{ partner_members : "has"
    partners ||--o{ cases : "handles (assisted/B2B2C)"
    rejection_reasons ||--o{ cases : "classified as"
    cases ||--o{ case_events : "append-only timeline"
    cases ||--o{ documents : "generated / uploaded"
    cases ||--o{ payments : "paid via"
    cases ||--o{ llm_calls : "token ledger"
    knowledge_sources ||--o{ knowledge_chunks : "chunked into"
    case_status_transitions }o--|| cases : "governs status changes"

    users {
        uuid id PK
        text phone UK "E.164, unique"
        text name
        locale locale "en | hi"
        user_role role "citizen | partner | admin"
        timestamptz created_at
        timestamptz updated_at
    }
    partners {
        uuid id PK
        text name
        partner_type type "csc_vle | cyber_cafe | ca | hr | other"
        text district
        text state
        int seat_limit
        bool active
    }
    partner_members {
        uuid partner_id PK, FK
        uuid user_id PK, FK
        text role
    }
    rejection_reasons {
        text code PK "e.g. NAME_MISMATCH"
        text label_en
        text label_hi
        text[] patterns "regexes, data not code"
        smallint severity "1-5"
        text remediation_summary
        bool active
    }
    cases {
        uuid id PK
        uuid user_id FK
        uuid partner_id FK "nullable"
        asset_type asset_type "epf (v1)"
        case_status status
        case_tier tier "free | diy | assisted"
        text rejection_code FK "nullable"
        text raw_rejection_text
        locale locale
        text graph_thread_id UK "LangGraph thread"
        timestamptz resolved_at
    }
    case_events {
        bigint id PK
        uuid case_id FK
        text kind
        event_actor actor "system | user | partner | llm"
        jsonb payload
        timestamptz created_at
    }
    documents {
        uuid id PK
        uuid case_id FK
        document_kind kind
        text blob_path "Azure Blob key"
        char64 sha256
        bigint size_bytes
        uuid created_by FK
    }
    payments {
        uuid id PK
        uuid case_id FK
        uuid user_id FK
        int amount_paise
        char3 currency
        text provider_order_id UK
        text provider_payment_id UK
        payment_status status
        jsonb raw
    }
    knowledge_sources {
        uuid id PK
        text title
        text url UK
        text publisher
        date effective_date
        asset_type asset_type
        char64 content_sha256
        timestamptz fetched_at
    }
    knowledge_chunks {
        bigint id PK
        uuid source_id FK
        int chunk_index
        text content
        vector embedding "vector(1024)"
        text[] rejection_codes "tags for direct lookup"
        jsonb metadata
    }
    llm_calls {
        bigint id PK
        uuid case_id FK
        text node
        text model
        int input_tokens
        int output_tokens
        int cache_read_tokens
        int latency_ms
        text stop_reason
    }
    case_status_transitions {
        case_status from_status PK
        case_status to_status PK
    }
```

---

## 2. Case lifecycle (enforced by `app.add_case_event` + `case_status_transitions`)

```mermaid
stateDiagram-v2
    [*] --> diagnosed
    diagnosed --> awaiting_documents
    awaiting_documents --> documents_ready
    documents_ready --> awaiting_documents : user must redo
    documents_ready --> filed
    filed --> awaiting_authority
    awaiting_authority --> resolved
    awaiting_authority --> escalated : SLA elapsed
    awaiting_authority --> awaiting_documents : authority asks for more
    escalated --> awaiting_authority
    escalated --> resolved
    diagnosed --> abandoned
    awaiting_documents --> abandoned
    documents_ready --> abandoned
    filed --> abandoned
    awaiting_authority --> abandoned
    escalated --> abandoned
    resolved --> [*]
    abandoned --> [*]
```

Any status change that is not an edge above is rejected by the database, not just by the app.

---

## 3. Why each table exists

| Table | One-line reason | What breaks without it |
|---|---|---|
| `users` | Identity by phone (India: phone is the identifier, not email) | No login, no WhatsApp notifications |
| `partners`, `partner_members` | The paying B2B2C customer and their staff | No seat billing, no partner queue |
| `rejection_reasons` | The taxonomy — the heart of the product. Patterns are **data**, so you can tune without deploying | Classification hard-coded in Python; SEO pages have no source |
| `cases` | One stuck-asset problem; `graph_thread_id` joins to LangGraph's checkpoint | Nothing |
| `case_events` | Append-only audit trail; every classification, LLM call, status change, partner action | No timeline UI, no evidence trail, no debugging |
| `documents` | Metadata for PDFs in Blob (bytes never go in Postgres) | Can't list or verify what was generated |
| `payments` | Razorpay orders and webhook outcomes | Can't tie money to cases |
| `knowledge_sources`, `knowledge_chunks` | Curated official corpus for RAG with citations | Steps have no citations → no trust |
| `llm_calls` | Token/latency ledger per node | Can't prove the <₹5/case cost target |
| `case_status_transitions` | Allowed edges of the state machine, as data | Illegal states creep in |

---

## 4. Stored procedures — deliberately few

Postgres functions are kept to things that **must** be true regardless of which code path writes:

| Function / trigger | Kind | Why in the database |
|---|---|---|
| `app.set_updated_at()` | trigger | Timestamps that no code path can forget |
| `app.forbid_mutation()` on `case_events` | trigger | Append-only is a guarantee, not a convention |
| `app.add_case_event(...)` | function | Atomic "write event + validate transition + update status" — the only sanctioned way to change `cases.status` |
| `app.search_knowledge(...)` | function | One place that encodes "tagged chunks first, then nearest neighbours" |
| `app.v_case_summary` | view | Read model for case lists; avoids N+1 queries from the API |

**What is *not* in the database on purpose:** rejection classification, letter drafting, document generation, payment logic. Those belong in Python where they are unit-testable, versioned with the app, and can call the LLM. Patterns are stored in `rejection_reasons.patterns` as data; the *engine* that applies them is `backend/app/services/taxonomy.py` — which you write.

---

## 5. Decisions recorded here (copy to DECISIONS.md)

- **Enums vs lookup tables:** Postgres enums for small, code-controlled sets (status, tier, actor). Adding a value is `ALTER TYPE ... ADD VALUE`. `rejection_reasons` is a table, not an enum, because it grows with the product and carries labels/patterns.
- **UUID for external-facing ids, bigint identity for high-volume internal rows** (`case_events`, `knowledge_chunks`, `llm_calls`).
- **`vector(1024)`:** dimension must equal your embedding model's output. Decide the embedding model *before* ingesting anything; changing dimension means re-embedding the corpus. (Voyage `voyage-3.5` defaults to 1024; OpenAI `text-embedding-3-small` is 1536 — if you choose the latter, edit `003_tables.sql` and `004_functions.sql` before running them.)
- **HNSW index with cosine ops:** fine for a corpus of a few hundred documents on a 2 GiB server. The `search_knowledge` function orders by a tag flag first, which prevents index use; acceptable at this corpus size, revisit past ~100k chunks.
- **LangGraph checkpointer tables live in schema `lg`**, created by the library's own `setup()`; never hand-create or migrate them.
- **Separate least-privilege role `stuckmoney_api`** for the API; the admin login is for migrations only.
