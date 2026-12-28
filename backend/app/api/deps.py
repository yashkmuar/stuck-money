from fastapi import Request

from app.services.taxonomy import RuleClassifier


def get_classifier(request: Request) -> RuleClassifier:
    return request.app.state.classifier
