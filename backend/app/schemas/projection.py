"""Pydantic schemas for `POST /insights/project`. Mirrors
`app.schemas.insights`'s split between the LLM-shaped piece
(`ProjectionNarrative`) and the full response (`ProjectionOut`) — history
and disclaimer are never part of what the LLM is asked to return."""

from datetime import date

from pydantic import BaseModel, field_validator


class ProjectionPathPoint(BaseModel):
    year: int
    value: float


class ProjectionNarrative(BaseModel):
    unchanged_path: list[ProjectionPathPoint]
    suggested_path: list[ProjectionPathPoint]
    reasoning: str
    assumed_returns: dict[str, float]

    @field_validator("reasoning")
    @classmethod
    def _reasoning_not_blank(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("reasoning must not be empty")
        return value


class ProjectionHistoryPoint(BaseModel):
    taken_at: date
    value: float


class ProjectionOut(BaseModel):
    history: list[ProjectionHistoryPoint]
    unchanged_path: list[ProjectionPathPoint]
    suggested_path: list[ProjectionPathPoint]
    reasoning: str
    assumed_returns: dict[str, float]
    disclaimer: str


class ProjectionIn(BaseModel):
    asset_class: str
    suggestion: str
    horizon_years: int
    currency: str

    @field_validator("horizon_years")
    @classmethod
    def _horizon_allowed(cls, value: int) -> int:
        if value not in (1, 5, 10):
            raise ValueError("horizon_years must be one of 1, 5, or 10")
        return value
