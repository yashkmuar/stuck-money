# Stuck-Money Recovery Copilot — Build Specification

*You write every line of code. This document tells you what to build, in what order, and why — not how to type it.*

Companion: `C:\Users\ykumar1\india-product-opportunities-2026-12.md` (the business case).

---

## 1. Principles

1. **Deterministic before probabilistic.** Rules and templates first; the LLM only where text is messy (parsing rejection messages) or generative (drafting letters).
2. **One database.** PostgreSQL holds relational data and vectors (pgvector). No second store until a measured reason exists.
3. **A case is a long-lived workflow.** It may sit for weeks waiting on EPFO. LangGraph with a Postgres checkpointer models this; everything else about LangGraph is optional.
4. **Citations or it didn't happen.** Every remediation step links to the official source chunk it came from.
5. **No portal automation.** You never log into EPFO/UDGAM on the user's behalf in v1.
6. **Nothing "agentic" in v1.** No A2A, no multi-agent. The partner hand-off is a REST endpoint shaped so it can become an A2A Agent Card later.

---

## 2. Repository layout

```
stuck-money/
├── README.md
├── .gitignore                      # node_modules, .next, __pycache__, .venv, .env*
├── .env.example                    # documented keys only, no secrets
├── docs/
│   ├── ARCHITECTURE.md             # this file
│   ├── DATA_MODEL.md               # tables + why each exists (you write this as you build)
│   └── DECISIONS.md                # ADR log: one entry per architectural choice
├── frontend/                       # Next.js (App Router, TypeScript)
│   ├── package.json
│   ├── next.config.ts
│   ├── tsconfig.json
│   ├── public/
│   └── src/
│       ├── app/
│       │   ├── layout.tsx
│       │   ├── page.tsx                     # landing: free diagnosis CTA
│       │   ├── (public)/
│       │   │   ├── diagnose/page.tsx        # paste rejection text → result
│       │   │   └── reasons/[slug]/page.tsx  # SEO page per rejection reason
│       │   ├── (app)/
│       │   │   ├── cases/page.tsx           # my cases
│       │   │   ├── cases/[id]/page.tsx      # timeline, checklist, documents
│       │   │   └── cases/new/page.tsx
│       │   ├── (partner)/
│       │   │   └── partner/cases/page.tsx   # VLE/CA queue (B2B2C tier)
│       │   └── api/                         # route handlers only for auth callbacks / webhook proxying
│       ├── components/
│       │   ├── ui/                 # buttons, inputs, cards
│       │   ├── case/               # CaseTimeline, ChecklistItem, DocumentCard
│       │   └── diagnose/           # RejectionInput, DiagnosisResult
│       ├── lib/
│       │   ├── api.ts              # typed fetch wrapper to backend
│       │   ├── auth.ts
│       │   └── i18n/               # en.json, hi.json + hook
│       ├── types/                  # DTO types mirrored from backend schemas
│       └── styles/
└── backend/                        # Python 3.12, FastAPI
    ├── pyproject.toml
    ├── alembic.ini
    ├── alembic/versions/
    ├── scripts/
    │   ├── ingest_corpus.py        # load circulars → chunk → embed → pgvector
    │   └── seed_taxonomy.py        # rejection reasons → DB
    ├── tests/
    │   ├── test_classify.py
    │   ├── test_graph.py
    │   └── evals/rejections.jsonl  # 100 real rejection strings with expected labels
    └── app/
        ├── main.py                 # FastAPI app, routers, CORS
        ├── config.py               # pydantic-settings; reads env / Key Vault
        ├── db/
        │   ├── session.py
        │   └── models.py           # SQLAlchemy models
        ├── schemas/                # pydantic request/response DTOs
        ├── api/
        │   ├── routes_diagnose.py
        │   ├── routes_cases.py
        │   ├── routes_documents.py
        │   ├── routes_partners.py  # hand-off endpoint (A2A-shaped later)
        │   └── routes_payments.py  # Razorpay webhook
        ├── services/
        │   ├── taxonomy.py         # rejection-reason rules (deterministic first)
        │   ├── retrieval.py        # pgvector similarity search over knowledge_chunks
        │   ├── documents.py        # PDF generation (joint declaration, cover letters)
        │   ├── notifications.py    # WhatsApp BSP client
        │   └── storage.py          # Azure Blob
        ├── llm/
        │   ├── client.py           # Anthropic SDK client (Foundry or first-party), model constants
        │   ├── prompts/            # one .md per node; frozen system prompts for caching
        │   └── schemas.py          # structured-output schemas per node
        └── graph/
            ├── state.py            # CaseState
            ├── nodes.py            # one function per node
            ├── graph.py            # LangGraph wiring + Postgres checkpointer
            └── runner.py           # start / resume a case graph by case_id
```

Why a monorepo: one developer, one deploy pipeline, shared DTO types by hand-mirroring (`frontend/src/types` ↔ `backend/app/schemas`). Why route groups `(public)/(app)/(partner)`: three audiences, three layouts, one codebase.

---

## 3. Data model (describe in DATA_MODEL.md as you create each table)

| Table | Purpose | Key columns (not exhaustive) |
|---|---|---|
| `users` | Citizens and partner staff | id, phone (unique), name, locale (`en`/`hi`), role (`citizen`/`partner`/`admin`), created_at |
| `partners` | VLE / CA / HR organisations | id, name, type, district, state, seat_limit, active |
| `partner_members` | Which users belong to which partner | partner_id, user_id, role |
| `cases` | One stuck-asset problem | id, user_id, partner_id (nullable), asset_type (`epf` in v1), status (enum below), rejection_code (FK to taxonomy), tier (`free`/`diy`/`assisted`), graph_thread_id, created_at, updated_at |
| `case_events` | Append-only timeline | id, case_id, kind, payload (jsonb), actor (`system`/`user`/`partner`/`llm`), created_at |
| `rejection_reasons` | Your taxonomy | code (PK), label_en, label_hi, patterns (text[] of regex/keywords), remediation_template_id, severity |
| `documents` | Generated PDFs and user uploads | id, case_id, kind, blob_path, sha256, created_at |
| `knowledge_sources` | One row per official document | id, title, url, publisher, effective_date, fetched_at |
| `knowledge_chunks` | RAG chunks | id, source_id, chunk_index, text, embedding (vector), metadata (jsonb) |
| `payments` | Razorpay orders | id, case_id, user_id, amount_paise, currency, provider_order_id, provider_payment_id, status, raw (jsonb) |

**Case status enum:** `diagnosed → awaiting_documents → documents_ready → filed → awaiting_authority → escalated → resolved | abandoned`.

Rules you should enforce in code, not just in your head:
- `case_events` is never updated or deleted.
- `rejection_code` must be resolvable deterministically first; store `classification_method` (`rule`/`llm`) in the event payload so you can measure how often the LLM was needed.
- Store the `knowledge_chunks.id` list used for every generated step in the event payload — that is your citation trail.

---

## 4. LangGraph case workflow

### State

`CaseState` (a TypedDict in `graph/state.py`) carries: `case_id`, `asset_type`, `raw_rejection_text`, `locale`, `rejection_code`, `classification_method`, `retrieved_chunk_ids`, `checklist` (list of steps with citations), `drafts` (letters keyed by kind), `documents` (ids), `tier`, `needs_human_review`, `status`, `last_error`.

Keep state small and serialisable. Large artefacts (PDF bytes) go to Blob; the state holds ids.

### Nodes and contracts

| Node | Input it relies on | Output it must set | Model | Notes |
|---|---|---|---|---|
| `classify_rejection` | `raw_rejection_text`, `locale` | `rejection_code`, `classification_method` | None first; `claude-haiku-5-5` fallback with strict structured output | Try `services/taxonomy.py` rules first. Only call the LLM if no rule matches. Label set is closed. |
| `retrieve_procedure` | `rejection_code`, `asset_type` | `retrieved_chunk_ids` | None (embeddings only) | Query `knowledge_chunks` filtered by asset_type; top-k by cosine similarity; also always include the chunks tagged to that `rejection_code`. |
| `draft_checklist_and_letters` | `retrieved_chunk_ids`, `rejection_code`, user profile | `checklist`, `drafts` | `claude-opus-5-5`, adaptive thinking, effort `medium` | Structured output. Every step must reference at least one chunk id. Reject output that cites nothing. |
| `human_review_gate` | `tier` | `needs_human_review` | None | For `assisted` tier, pause (LangGraph interrupt) until a partner approves/edits drafts. |
| `generate_documents` | `drafts`, user profile | `documents` | None | PDF generation via templates; upload to Blob; write `documents` rows. |
| `track_status` | user/partner updates | `status` | None | Driven by external events (user marks "filed", authority responds). This node is re-entered over days/weeks — hence the checkpointer. |
| `escalate` | `status`, elapsed time | `drafts` (escalation letter), `status=escalated` | `claude-opus-5-5`, effort `low` | Template-first (EPFiGMS/CPGRAMS); LLM only personalises. |

### Edges

`classify_rejection → retrieve_procedure → draft_checklist_and_letters → human_review_gate → generate_documents → track_status`, with `track_status → escalate` when the authority SLA elapses, and `escalate → track_status`. Terminal: `resolved` or `abandoned`.

### Persistence

Use LangGraph's Postgres checkpointer so that `runner.py` can `start(case_id)` and later `resume(case_id, event)`. `cases.graph_thread_id` is the join key. If you ever find yourself storing workflow state in two places, stop and pick one.

---

## 5. LLM usage rules

- SDK: official Anthropic Python SDK. On Azure, use the Foundry client; otherwise the first-party client. Never Azure OpenAI, never OpenAI-compatible shims.
- Models: `claude-opus-5-5` default; `claude-haiku-5-5` only for `classify_rejection` and Hindi↔English normalisation, and only after `tests/evals/rejections.jsonl` shows acceptable accuracy.
- Thinking: adaptive (the default on these models); control depth with `output_config.effort`, not token budgets.
- Output: structured outputs (`output_config.format`) with a schema from `llm/schemas.py` for anything that lands in the database. Never regex an LLM's prose.
- Prompts: one markdown file per node in `llm/prompts/`, frozen text first, volatile data last, so prompt caching works. Check `usage.cache_read_input_tokens` is non-zero in a test.
- Safety: check `stop_reason` before reading content; on `refusal`, record a `case_event` and route to human review rather than retrying blindly.
- Cost: log input/output tokens per node into `case_events`. Your target is under ₹5 per case with Haiku-heavy routing.

---

## 6. Environment variables (`.env.example`)

Backend: `DATABASE_URL`, `ANTHROPIC_API_KEY` *or* Foundry credentials (`ANTHROPIC_FOUNDRY_API_KEY`, resource name), `AZURE_STORAGE_CONNECTION_STRING`, `BLOB_CONTAINER`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, `WHATSAPP_BSP_API_KEY`, `WHATSAPP_SENDER_ID`, `APP_ENV`, `CORS_ORIGINS`, `EMBEDDING_MODEL` (whatever you choose for pgvector embeddings — document the choice in DECISIONS.md).

Frontend: `NEXT_PUBLIC_API_BASE_URL`, auth provider keys, `NEXT_PUBLIC_DEFAULT_LOCALE`.

Secrets live in Azure Key Vault in deployed environments; `.env` only locally.

---

## 7. Build order (learning path)

Each step ends with something you can run and a line in `DECISIONS.md`.

1. **`backend/app/db` + Alembic.** Create `users`, `cases`, `case_events`, `rejection_reasons`. Write the first migration by hand; read it back until you understand every line.
2. **`services/taxonomy.py` + `tests/test_classify.py`.** Build the rejection taxonomy from real EPFO strings. Pure Python, no LLM, test-driven. This is the heart of the product.
3. **One FastAPI route: `POST /diagnose`.** Text in, `rejection_code` out. Learn dependency injection, pydantic schemas, error handling.
4. **`llm/client.py` + one structured-output call.** Make the LLM fallback for classification work. Write the eval runner over `rejections.jsonl`.
5. **`knowledge_sources`/`knowledge_chunks` + `scripts/ingest_corpus.py` + `services/retrieval.py`.** Enable pgvector, ingest ten documents, run a similarity query by hand in psql before wiring it to code.
6. **`graph/` with two nodes** (`classify_rejection`, `retrieve_procedure`) and the Postgres checkpointer. Start, stop the process, resume. Only then add `draft_checklist_and_letters`.
7. **`services/documents.py`.** One PDF template (joint declaration). Upload to Blob.
8. **Frontend: `(public)/diagnose`.** Next.js App Router, server action calling `POST /diagnose`, i18n with `en.json`/`hi.json`.
9. **Cases UI + Razorpay** (`(app)/cases/*`, `routes_payments.py` webhook with signature verification).
10. **WhatsApp notifications, `track_status`, `escalate`.**
11. **`(partner)/` mode + `routes_partners.py` hand-off.** This is your paid B2B2C product; design the endpoint contract so it can be described as an A2A Agent Card later without changing semantics.
12. **SEO pages `reasons/[slug]`** generated from the taxonomy table.

What to deliberately skip until there are paying users: OCR, multi-asset (UDGAM/IEPF/insurance), native apps, A2A, multi-agent, admin dashboards beyond psql.

---

## 8. Definition of done for the MVP

- 100-string eval: rules + fallback classify ≥ 90% correctly (you set the bar; measure it).
- A case can be created, paid for, produce a cited checklist and a PDF, be resumed a week later, and be escalated.
- Hindi UI works end-to-end on a low-end Android browser.
- One real VLE or CA has processed a real case in partner mode.
- You can explain every file in this tree without opening it.
