"""Deterministic rejection-reason classifier (ADR-002).

Pure Python on purpose: rules come in from outside, so this module can be
exercised with plain lists and no database.
"""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass
from typing import Literal

UNKNOWN_CODE = "UNKNOWN"
Method = Literal["rule", "llm", "manual"]


@dataclass(frozen=True)
class RejectionRule:
    code: str
    label_en: str
    label_hi: str | None
    severity: int
    remediation_summary: str | None
    patterns: tuple[re.Pattern[str], ...] = ()

    @classmethod
    def build(
        cls,
        *,
        code: str,
        label_en: str,
        label_hi: str | None,
        severity: int,
        remediation_summary: str | None,
        patterns: Iterable[str],
    ) -> RejectionRule:
        """Compile the raw regex strings once, here, not on every request."""
        compiled = tuple(re.compile(p, re.IGNORECASE) for p in patterns if p and p.strip())
        return cls(
            code=code,
            label_en=label_en,
            label_hi=label_hi,
            severity=severity,
            remediation_summary=remediation_summary,
            patterns=compiled,
        )


@dataclass(frozen=True)
class Candidate:
    code: str
    hits: int
    first_match: str


@dataclass(frozen=True)
class Classification:
    code: str
    confidence: float
    method: Method
    candidates: tuple[Candidate, ...]

    @property
    def is_unknown(self) -> bool:
        return self.code == UNKNOWN_CODE


def normalise(text: str) -> str:
    """Lower-case and collapse whitespace so patterns need not care about either."""
    return re.sub(r"\s+", " ", text).strip().lower()


class RuleClassifier:
    def __init__(self, rules: Iterable[RejectionRule]) -> None:
        self._rules: dict[str, RejectionRule] = {r.code: r for r in rules}
        if UNKNOWN_CODE not in self._rules:
            raise ValueError(f"rules must include a {UNKNOWN_CODE} entry")

    def rule(self, code: str) -> RejectionRule:
        return self._rules[code]

    def classify(self, text: str) -> Classification:
        haystack = normalise(text)
        candidates: list[Candidate] = []

        for rule in self._rules.values():
            hits = 0
            first: str | None = None
            for pattern in rule.patterns:
                match = pattern.search(haystack)
                if match:
                    hits += 1
                    if first is None:
                        first = match.group(0)
            if hits and first is not None:
                candidates.append(Candidate(code=rule.code, hits=hits, first_match=first))

        if not candidates:
            return Classification(code=UNKNOWN_CODE, confidence=0.0, method="rule", candidates=())

        candidates.sort(key=lambda c: (c.hits, self._rules[c.code].severity), reverse=True)
        best = candidates[0]
        return Classification(
            code=best.code,
            confidence=self._confidence(candidates),
            method="rule",
            candidates=tuple(candidates),
        )

    @staticmethod
    def _confidence(ranked: list[Candidate]) -> float:
        best = ranked[0]
        score = 0.85 if best.hits >= 2 else 0.6
        if len(ranked) > 1 and ranked[1].hits == best.hits:
            score -= 0.25  # two rules tied: ambiguous, flag for review
        return round(score, 2)
