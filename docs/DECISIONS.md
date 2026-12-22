# Decision log

One entry per architectural or product decision. Newest at the bottom. Format: context → decision → consequences.
Reversing a decision gets a new entry that links back; never edit history.

---

## ADR-001 · 2026-12-11 · EPF only in v1

**Context.** Unclaimed assets span EPF, bank deposits (UDGAM), IEPF shares, insurance, mutual funds. A solo developer
cannot build credible flows for all five.
**Decision.** v1 handles EPF claim rejections only. `app.asset_type` enum has one value on purpose.
**Consequences.** Smaller corpus, one taxonomy, one set of documents. Other asset types are added as new enum values
and new graph sub-flows, not a redesign.

## ADR-002 · 2026-12-11 · Deterministic classification first, LLM as fallback

**Context.** EPFO rejection reasons are a finite, enumerable set. LLM-only classification is slower, costs money,
and is harder to test.
**Decision.** `services/taxonomy.py` applies regex patterns from `app.rejection_reasons`. The LLM is called only when
no rule matches or confidence is low. Every classification records its `method` (`rule` / `llm` / `manual`).
**Consequences.** Needs a real eval set (`backend/tests/evals/rejections.jsonl`, target 100 strings) before trusting
either path. Accuracy is a number we can quote.

## ADR-003 · 2026-12-11 · LangGraph as the persisted case state machine, not a multi-agent system

**Context.** A case lives for days to weeks and must resume. "Multi-agent" and A2A add complexity with no v1 payoff.
**Decision.** One graph, deterministic nodes, Postgres checkpointer in schema `lg`. A2A is deferred to v2; the partner
hand-off is a plain REST endpoint shaped so it can be wrapped as an A2A Agent Card later.
**Consequences.** Graph state and business state are separate: `app.cases` is the source of truth; `lg.*` is
resumable execution state.

## ADR-004 · 2026-12-12 · Status changes only through `app.add_case_event`

**Context.** Illegal status jumps and silent edits to history would make the timeline untrustworthy.
**Decision.** `case_status_transitions` table defines legal edges; `add_case_event` is the only sanctioned writer;
`case_events` and `llm_calls` are append-only via trigger. The API role has no UPDATE/DELETE on those tables.
**Consequences.** Application code must never `UPDATE cases SET status`. Adding a new status means adding edges in
`005_seed.sql` (and later an Alembic migration).

## ADR-005 · 2026-12-12 · `vector(1024)` embeddings, HNSW cosine index

**Context.** Dimension is fixed at table creation; changing it later means re-embedding the corpus.
**Decision.** 1024 dimensions (Voyage voyage-3.5). Embedding model is pinned in `.env` as `EMBEDDING_MODEL`.
**Consequences.** Switching to a 1536-dim model requires altering the column and re-ingesting. Decide before ingest.

## ADR-006 · 2026-12-13 · Claude via Anthropic SDK, not Azure OpenAI

**Context.** Stack is on Azure, but the drafting quality and structured-output support matter more than keeping
one vendor.
**Decision.** `claude-opus-5-5` for drafting/escalation text, `claude-haiku-5-5` for classification fallback after
eval. Structured outputs for anything that feeds the database. Prompt caching on frozen system prompts.
Access via first-party API or Claude in Microsoft Foundry; credentials in Key Vault later, `.env` now.
**Consequences.** Per-case cost is tracked in `app.llm_calls` and must stay under the target set in ARCHITECTURE.md.

## ADR-007 · 2026-12-13 · Development on employer Azure credit; move before first real user

**Context.** Visual Studio subscription credit (~₹12,500/month) is available on the Insight tenant. IP-assignment
and Microsoft dev/test-only terms make it unsuitable for production or real personal data.
**Decision.** Use it for learning and development with synthetic data only. Move to a personal subscription in
Central India before whichever comes first: first external pilot user, or first Razorpay payment test.
**Consequences.** No real citizen data (phone numbers, rejection text from actual cases) in this database.
Code lives in a personal GitHub account. Migration is cheap today (six SQL scripts) and gets expensive later.

## ADR-008 · 2026-12-21 · Repository location

**Context.** Repo created under `OneDrive - Insight\stuck-money`.
**Decision.** Accepted for now. Revisit if OneDrive sync fights `node_modules` / `.venv`, which is common.
**Consequences.** If sync problems appear, move the working copy to a local path (e.g. `C:\dev\stuck-money`)
and rely on git, not OneDrive, as the backup.
