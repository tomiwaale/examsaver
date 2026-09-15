"""What a transcription provider hands back, independent of which one ran."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass
class TranscriptionResult:
    transcript: str

    # The provider's own measurement of the audio, and the number we were
    # actually billed for. Never the client's claim — that one only ever gates
    # the quota check before anything has been spent.
    duration_seconds: float

    # Provider-side id for the job, kept so a support question about one
    # specific bad transcript can be traced without guessing.
    request_id: str = ""

    speaker_count: int = 1
    model: str = ""

    @property
    def is_empty(self) -> bool:
        return not self.transcript.strip()
