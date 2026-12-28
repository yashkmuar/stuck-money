from sqlalchemy import select
from sqlalchemy.orm import Session

from app.db.models import RejectionReason
from app.services.taxonomy import RejectionRule

def load_rejection_rule(session: Session, asset_type: str = "epf") -> list[RejectionRule]:
    stmt = select(RejectionReason).where(
        RejectionReason.asset_type == asset_type,
        RejectionReason.active.is_(True),
    )

    rows = session.scalars(stmt).all()

    return [
        RejectionRule.build(
            code = row.code,
            label_en==row.label_en,
            label_hi=row.label_hi,
            severity=row.severity,
            remediation_summary=row.remediation_summary,
            patterns=row.patterns or [],
        )
        for row in rows
    ]
