from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.routes_diagnose import router as diagnose_router
from app.config import get_settings
from app.db.repositories import load_rejection_rules
from app.db.session import SessionLocal
from app.services.taxonomy import RuleClassifier


@asynccontextmanager
async def lifespan(app: FastAPI):
    with SessionLocal() as session:
        rules = load_rejection_rules(session)
    app.state.classifier = RuleClassifier(rules)
    yield


settings = get_settings()

app = FastAPI(title="stuck-money API", version="0.1.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=[settings.frontend_origin],
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(diagnose_router)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok", "env": settings.app_env}