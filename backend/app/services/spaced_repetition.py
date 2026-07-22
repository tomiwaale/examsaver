from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone


_RATING_QUALITY = {
    "again": 0,
    "hard": 2,
    "good": 4,
    "easy": 5,
}


@dataclass(frozen=True)
class ReviewState:
    interval_days: int
    ease_factor: float
    repetitions: int
    reviewed_at: datetime
    next_review_at: datetime


def compute_sm2(
    *,
    rating: str,
    prev_repetitions: int,
    prev_ease_factor: float,
    prev_interval_days: int,
    now: datetime | None = None,
) -> ReviewState:
    if rating not in _RATING_QUALITY:
        raise ValueError(f"Unsupported rating: {rating}")

    q = _RATING_QUALITY[rating]
    reviewed_at = now or datetime.now(timezone.utc)

    if q < 3:
        repetitions = 0
        interval_days = 1
    else:
        if prev_repetitions == 0:
            interval_days = 1
        elif prev_repetitions == 1:
            interval_days = 6
        else:
            interval_days = round(prev_interval_days * prev_ease_factor)
            interval_days = max(1, min(interval_days, 365))
        repetitions = prev_repetitions + 1

    ease_factor = prev_ease_factor + 0.1 - (5 - q) * (0.08 + (5 - q) * 0.02)
    ease_factor = max(1.3, min(ease_factor, 4.0))

    next_review_at = (
        reviewed_at + timedelta(minutes=1)
        if rating == "again"
        else reviewed_at + timedelta(days=interval_days)
    )

    return ReviewState(
        interval_days=interval_days,
        ease_factor=ease_factor,
        repetitions=repetitions,
        reviewed_at=reviewed_at,
        next_review_at=next_review_at,
    )

#a comment 
