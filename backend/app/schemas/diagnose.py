from typing import Literal

from pydantic import BaseModel, Field


class DiagnoseRequest(BaseModel):
    text: str = Field(min_length=10, max_length=4000, description="Rejection text as shown by EPFO")
    locale: Literal["en", "hi"] = "en"


class CandidateOut(BaseModel):
    code: str
    hits: int
    first_match: str


class DiagnoseResponse(BaseModel):
    code: str
    label: str
    severity: int
    confidence: float
    method: Literal["rule", "llm", "manual"]
    needs_review: bool
    remediation_summary: str | None
    candidates: list[CandidateOut]
