# stuck-money

Self-serve copilot for Indians whose EPF claim was rejected: classify the rejection reason, produce the exact
remediation checklist and pre-filled documents, track the case, escalate when the authority stalls.
Sold as a per-seat tool to CSC VLEs, cyber cafés, CAs and HR teams; free diagnosis for citizens is the funnel.

## Layout

| Path | What lives here |
|---|---|
| `docs/` | Architecture, data model, decision log. Read `ARCHITECTURE.md` first. |
| `db/sql/` | Hand-run PostgreSQL baseline (001–006). Alembic takes over after this. |
| `backend/` | Python 3.12, FastAPI, SQLAlchemy, LangGraph. |
| `frontend/` | Next.js (App Router, TypeScript). |

## Status

- [x] Database baseline runs clean on Azure PostgreSQL 18 (`db/sql/006_smoke_test.sql` prints four `OK`).
- [ ] `backend/app/services/taxonomy.py` + tests
- [ ] First FastAPI route: `POST /diagnose`
- [ ] LLM client + one structured-output call
- [ ] LangGraph case flow (two nodes)
- [ ] Frontend diagnose page

## Run (to be filled in as each part exists)

```
# backend
cd backend
python -m venv .venv && .venv\Scripts\activate
pip install -e .
uvicorn app.main:app --reload

# frontend
cd frontend
npm install
npm run dev
```
