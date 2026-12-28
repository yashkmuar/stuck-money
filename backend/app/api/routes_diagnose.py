from fastapi import APIRouter, Depends

from app.api.deps import get_classifier
from app.config import Settings, get_settings
from app.schemas.diagnose import CandidateOut, DiagnoseRequest, DiagnoseResponse
from app.services.taxonomy import RuleClassifier

router = APIRouter(prefix="/diagnose", tags=["diagnose"])


@router.post("", response_model=DiagnoseResponse)
def diagnose(
    body: DiagnoseRequest,
    classifier: RuleClassifier = Depends(get_classifier),
    settings: Settings = Depends(get_settings),
) -> DiagnoseResponse:
    result = classifier.classify(body.text)
    rule = classifier.rule(result.code)
    label = rule.label_hi if body.locale == "hi" and rule.label_hi else rule.label_en

    return DiagnoseResponse(
        code=result.code,
        label=label,
        severity=rule.severity,
        confidence=result.confidence,
        method=result.method,
        needs_review=result.is_unknown or result.confidence < settings.rule_confidence_threshold,
        remediation_summary=rule.remediation_summary,
        candidates=[CandidateOut(code=c.code, hits=c.hits, first_match=c.first_match) for c in result.candidates],
    )
