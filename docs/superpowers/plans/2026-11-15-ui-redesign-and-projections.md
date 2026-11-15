# PersonFin UI Redesign & Forward Projections Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Re-theme PersonFin in the approved dark "Data-Dense Fintech" style, replace the dashboard's single-line sparkline with a redrawable multi-line chart groupable by account/asset-class/currency, and add a forward-projection screen reachable by tapping an Insights suggestion.

**Architecture:** Backend adds one new read endpoint (`GET /dashboard/trend`, built by generalizing the existing per-date carry-forward sweep in `services/dashboard.py` to track values per group key instead of one total) and one new write-shaped endpoint (`POST /insights/project`, backed by a new `services/projections.py` that mirrors `services/insights.py`'s OpenAI-call structure exactly). Frontend adds a new dark `ThemeData`, a new multi-line `fl_chart` widget consumed by an extended `DashboardProvider`, and a new `ProjectionProvider`/`ProjectionScreen` pair reachable from a newly-tappable `ActionItem` row on the Insights screen.

**Tech Stack:** FastAPI + SQLAlchemy + Pydantic (backend), Flutter + Provider + go_router + fl_chart (frontend), OpenAI `gpt-4o-mini` via the existing deadline-guarded `httpx` pattern.

**Spec:** `docs/superpowers/specs/2026-11-15-ui-redesign-and-projections-design.md`

## Global Constraints

- No new third-party chart library — every new chart uses `fl_chart` (already a dependency, `^1.3.1`).
- No new AI provider or model — projections call OpenAI's `https://api.openai.com/v1/chat/completions` with model `gpt-4o-mini`, the same `OPENAI_API_KEY`, the same deadline-guarded-thread HTTP pattern already in `app/services/insights.py`.
- Dark theme (`#0E0F14` background) is the **only** theme — no light-mode variant, no `ThemeMode.system`.
- Approved palette (exact hex, from `docs/superpowers/specs/2026-11-15-ui-redesign-and-projections-design.md`'s "Visual design" section): background `#0E0F14`, card/panel `#13141A`, chip `#1C1E27`; borders `#1C1E27`/`#20222C`/`#262833`; primary text `#E7E9EE`, secondary text `#6B7080`/`#9AA0AD`; accent/equity `#8FA8FF`; positive/cash/"suggested path" `#4ADE80`; warning/crypto `#F59E0B`; bond `#A78BFA`; "if unchanged" dashed line `#6B7080`. Numeric figures use a monospace font family; everything else keeps the existing system sans-serif stack.
- `GET /dashboard/trend`'s `group_by=none` series must be byte-identical (same dates, same values) to `GET /dashboard`'s existing `trend` field — this is a named anti-goal in the spec, not an incidental nicety.
- `POST /insights/project`'s response schema fields are all structurally required (not `Optional`) — the disclaimer and history must never be omittable by construction.

## Review Focus

- `GET /dashboard/trend?group_by=none` must match `GET /dashboard`'s own `trend` field exactly (same dates/values) — a refactor bug here silently ships a wrong "Total" line. (Task 1)
- `POST /insights/project` with `horizon_years` outside `{1, 5, 10}` must 422, not silently clamp or pass the value through to the LLM prompt. (Task 3)
- `POST /insights/project` when the user's `dashboard.net_worth == 0` must 422 with no OpenAI call made, never a zero-filled `ProjectionOut`. (Task 3)
- `POST /insights/project` for an `asset_class` that is valid but currently has no matching drift flag (the allocation is no longer off target by the time the user taps through) must still produce a projection using the asset class's real target/actual percentages, not a 404/500 or a projection built from a stale drift snapshot. (Task 3)
- Rapidly switching the projection screen's horizon (e.g. tapping 1Y then 5Y before the first request resolves) must never let the stale 1Y response overwrite the 5Y state once it arrives. (Task 10)

---

## Task 1: Backend — grouped trend sweep + `GET /dashboard/trend`

**Files:**
- Modify: `backend/app/schemas/dashboard.py`
- Modify: `backend/app/services/dashboard.py`
- Modify: `backend/app/routers/dashboard.py`
- Test: `backend/tests/test_dashboard.py`

**Interfaces:**
- Produces: `TrendSeriesPoint(taken_at: date, value: float)`, `TrendSeries(key: str, points: list[TrendSeriesPoint])`, `GroupedTrendOut(series: list[TrendSeries])` in `app/schemas/dashboard.py`; `build_grouped_trend(db: Session, user_id: int, display_currency: str, group_by: str, fx_provider: FXRateProvider) -> GroupedTrendOut` in `app/services/dashboard.py`; `GET /dashboard/trend?currency=...&group_by=none|account|asset_class|currency`. Task 5 (frontend `DashboardApi.getTrend`) consumes this response shape exactly.

- [ ] **Step 1: Write the failing regression test**

In `backend/tests/test_dashboard.py`, add:

```python
def test_trend_group_by_none_matches_dashboard_trend_exactly(client, auth_header_for):
    headers = auth_header_for("groupnone@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-10-01", 1000.0))
    _post_snapshot(client, headers, broker, _cash_snapshot("2026-10-15", 500.0))

    dashboard = client.get("/dashboard?currency=USD", headers=headers).json()
    trend = client.get("/dashboard/trend?currency=USD&group_by=none", headers=headers).json()

    assert trend["series"] == [
        {
            "key": "Total",
            "points": [
                {"taken_at": point["taken_at"], "value": point["net_worth"]}
                for point in dashboard["trend"]
            ],
        }
    ]
```

- [ ] **Step 2: Write the grouping and validation tests**

```python
def test_trend_group_by_asset_class_sums_each_classes_holdings_across_accounts(client, auth_header_for):
    headers = auth_header_for("groupasset@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")
    _post_snapshot(client, headers, bank, {
        "taken_at": "2026-10-01",
        "holdings": [{"label": "Cash", "asset_class": "cash", "quantity": None, "value": 500.0, "currency": "USD", "country": "CA"}],
    })
    _post_snapshot(client, headers, broker, {
        "taken_at": "2026-10-01",
        "holdings": [{"label": "VFV", "asset_class": "equity", "quantity": 1, "value": 300.0, "currency": "USD", "country": "CA"}],
    })

    body = client.get("/dashboard/trend?currency=USD&group_by=asset_class", headers=headers).json()
    series_by_key = {s["key"]: s["points"] for s in body["series"]}

    assert series_by_key["cash"] == [{"taken_at": "2026-10-01", "value": 500.0}]
    assert series_by_key["equity"] == [{"taken_at": "2026-10-01", "value": 300.0}]


def test_trend_group_by_account_gives_one_series_per_account(client, auth_header_for):
    headers = auth_header_for("groupaccount@example.com")
    bank = _create_account(client, headers, "Bank")
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-10-01", 200.0))

    body = client.get("/dashboard/trend?currency=USD&group_by=account", headers=headers).json()

    assert body["series"] == [{"key": "Bank", "points": [{"taken_at": "2026-10-01", "value": 200.0}]}]


def test_trend_rejects_unsupported_group_by(client, auth_header_for):
    headers = auth_header_for("badgroup@example.com")
    response = client.get("/dashboard/trend?currency=USD&group_by=country", headers=headers)
    assert response.status_code == 422


def test_trend_rejects_unsupported_currency(client, auth_header_for):
    headers = auth_header_for("badcurrency@example.com")
    response = client.get("/dashboard/trend?currency=XYZ&group_by=none", headers=headers)
    assert response.status_code == 422
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd backend && pytest tests/test_dashboard.py -k group_by -v`
Expected: FAIL (404/`GroupedTrendOut` not defined / route not found).

- [ ] **Step 4: Add the schemas**

In `backend/app/schemas/dashboard.py`, add (after the existing `TrendPoint`/`DashboardOut`):

```python
class TrendSeriesPoint(BaseModel):
    taken_at: date
    value: float

class TrendSeries(BaseModel):
    key: str
    points: list[TrendSeriesPoint]

class GroupedTrendOut(BaseModel):
    series: list[TrendSeries]
```

- [ ] **Step 5: Generalize the trend sweep in `services/dashboard.py`**

Replace `_build_trend_usd` with a per-group-key sweep, keeping it the single implementation both the old field and the new endpoint use (this is what makes the Review Focus regression impossible by construction, not just by a passing test today):

```python
def _snapshot_breakdown_usd(snapshot: Snapshot, group_by: str, account_name: str) -> dict[str, float]:
    """This account's contribution, broken down by `group_by`, for one
    snapshot. `"none"`/`"account"` never split within an account (one
    key each); `"asset_class"`/`"currency"` split by that holding field."""
    ...

def _build_grouped_trend_usd(accounts: list[Account], group_by: str) -> list[tuple[Date, dict[str, float]]]:
    """Same carry-forward sweep as the old `_build_trend_usd`, generalized
    to carry forward each account's latest *breakdown* dict (not just its
    total) and sum those dicts per date, per key."""
    ...

def _build_trend_usd(accounts: list[Account]) -> list[tuple[Date, float]]:
    return [(day, groups.get("Total", 0.0)) for day, groups in _build_grouped_trend_usd(accounts, "none")]
```

`_snapshot_breakdown_usd` returns `{"Total": _snapshot_total_usd(snapshot)}` for `group_by == "none"`, `{account_name: _snapshot_total_usd(snapshot)}` for `"account"`, and for `"asset_class"`/`"currency"` sums each holding's `value_usd` into a `defaultdict(float)` keyed by `holding.asset_class` or `holding.currency` respectively; raise `ValueError` for anything else. `_build_grouped_trend_usd` is `_build_trend_usd`'s old algorithm with `current: list[dict[str, float]]` (default `{}` per account) instead of `list[float]`, and the per-date combine step sums the dicts in `current` key-by-key into one `dict[str, float]` per date (use a `defaultdict(float)` for the combine, converted back with `dict(...)`).

Add `build_grouped_trend`:

```python
def build_grouped_trend(
    db: Session,
    user_id: int,
    display_currency: str,
    group_by: str,
    fx_provider: FXRateProvider,
) -> GroupedTrendOut:
    ...
```

Query accounts the same way `build_dashboard` does (same `joinedload` options, same filter), fetch `usd_to_display` the same way, then build one `TrendSeries` per key seen across `_build_grouped_trend_usd(accounts, group_by)`, converting each point's USD value with `usd_to_display`.

- [ ] **Step 6: Add the router endpoint**

In `backend/app/routers/dashboard.py`, add a module-level `GROUP_BY_VALUES = {"none", "account", "asset_class", "currency"}` and:

```python
@router.get("/trend", response_model=GroupedTrendOut)
def get_dashboard_trend(
    currency: str = Query(..., description="ISO currency code to display amounts in"),
    group_by: str = Query(..., description="One of none|account|asset_class|currency"),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    fx_provider: fx.FXRateProvider = Depends(fx.get_fx_provider),
) -> GroupedTrendOut:
    ...
```

Validate `currency` the same way `get_dashboard` does, then validate `group_by in GROUP_BY_VALUES` (422 with `f"Unsupported group_by: {group_by}"` if not), then call `build_grouped_trend`.

- [ ] **Step 7: Run the tests to verify they pass**

Run: `cd backend && pytest tests/test_dashboard.py -v`
Expected: PASS (all tests in the file, including the pre-existing ones — confirms the refactor didn't change `_build_trend_usd`'s behavior).

- [ ] **Step 8: Commit**

```bash
git add backend/app/schemas/dashboard.py backend/app/services/dashboard.py backend/app/routers/dashboard.py backend/tests/test_dashboard.py
git commit -m "feat: add GET /dashboard/trend grouped by account/asset class/currency"
```

---

## Task 2: Backend — `services/projections.py` (OpenAI projection generator)

**Files:**
- Create: `backend/app/schemas/projection.py`
- Create: `backend/app/services/projections.py`
- Test: `backend/tests/test_projections.py`

**Interfaces:**
- Consumes: `DashboardOut` (`app/schemas/dashboard.py`), `DriftFlag` (`app/schemas/target.py`), `app/config.get_settings()`.
- Produces: `ProjectionPathPoint(year: int, value: float)`, `ProjectionNarrative(unchanged_path: list[ProjectionPathPoint], suggested_path: list[ProjectionPathPoint], reasoning: str, assumed_returns: dict[str, float])`, `ProjectionHistoryPoint(taken_at: date, value: float)`, `ProjectionOut(history: list[ProjectionHistoryPoint], unchanged_path: list[ProjectionPathPoint], suggested_path: list[ProjectionPathPoint], reasoning: str, assumed_returns: dict[str, float], disclaimer: str)`, `ProjectionIn(asset_class: str, suggestion: str, horizon_years: int, currency: str)` in `app/schemas/projection.py`; `ProjectionFailed(Exception)` (with `.category`), `ProjectionGenerator` protocol with `generate(dashboard: DashboardOut, drift_flag: DriftFlag, suggestion: str, horizon_years: int) -> ProjectionNarrative`, `OpenAIProjectionGenerator`, `UnconfiguredProjectionGenerator`, `get_projection_generator()` FastAPI dependency — Task 3 consumes all of these.

- [ ] **Step 1: Write the schema file**

Create `backend/app/schemas/projection.py`:

```python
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
```

- [ ] **Step 2: Write the failing generator tests**

Create `backend/tests/test_projections.py`, mirroring `test_insights_service.py`'s `httpx.MockTransport` style exactly:

```python
import json

import httpx
import pytest

from app.schemas.dashboard import DashboardOut
from app.schemas.target import DriftFlag
from app.services.projections import OpenAIProjectionGenerator, ProjectionFailed


def _dashboard():
    return DashboardOut(
        net_worth=1000.0, currency="USD", by_asset_class={}, by_country={}, accounts=[], trend=[],
    )


def _drift_flag():
    return DriftFlag(asset_class="crypto", target_pct=10.0, actual_pct=16.0, delta_pct=6.0)


def test_openai_projection_generator_parses_valid_response():
    def handler(request):
        body = {"choices": [{"message": {"content": json.dumps({
            "unchanged_path": [{"year": 0, "value": 1000.0}, {"year": 5, "value": 1200.0}],
            "suggested_path": [{"year": 0, "value": 1000.0}, {"year": 5, "value": 1300.0}],
            "reasoning": "Trimming crypto toward target reduces volatility.",
            "assumed_returns": {"crypto": 8.0, "bond": 3.0},
        })}}]}
        return httpx.Response(200, json=body)
    client = httpx.Client(transport=httpx.MockTransport(handler))
    generator = OpenAIProjectionGenerator(api_key="k", client=client)

    result = generator.generate(
        dashboard=_dashboard(), drift_flag=_drift_flag(), suggestion="Trim crypto to target.", horizon_years=5,
    )
    assert result.suggested_path[-1].value == 1300.0
    assert result.assumed_returns["crypto"] == 8.0


def test_openai_projection_generator_wraps_bad_status_as_projection_failed():
    def handler(request):
        return httpx.Response(500, text="server error")
    client = httpx.Client(transport=httpx.MockTransport(handler))
    generator = OpenAIProjectionGenerator(api_key="k", client=client)
    with pytest.raises(ProjectionFailed):
        generator.generate(dashboard=_dashboard(), drift_flag=_drift_flag(), suggestion="x", horizon_years=1)


def test_openai_projection_generator_wraps_malformed_content_as_projection_failed():
    def handler(request):
        return httpx.Response(200, json={"choices": [{"message": {"content": "not json"}}]})
    client = httpx.Client(transport=httpx.MockTransport(handler))
    generator = OpenAIProjectionGenerator(api_key="k", client=client)
    with pytest.raises(ProjectionFailed):
        generator.generate(dashboard=_dashboard(), drift_flag=_drift_flag(), suggestion="x", horizon_years=1)
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd backend && pytest tests/test_projections.py -v`
Expected: FAIL (`ModuleNotFoundError: app.services.projections`).

- [ ] **Step 4: Implement `services/projections.py`**

Mirror `backend/app/services/insights.py`'s structure exactly (same file layout: module docstring, constants, exception class, protocol, real implementation, unconfigured fallback, dependency). Specific differences from that file:

- Constants: `OPENAI_API_URL`, `OPENAI_MODEL = "gpt-4o-mini"`, `OPENAI_HTTP_TIMEOUT_SECONDS = 15.0` (same values, own copies — each service file in this codebase defines its own rather than importing another service's).
- `ProjectionFailed(Exception)` with the same `__init__(self, message: str = "", category: str = "unknown")` shape as `InsightGenerationFailed`.
- `class ProjectionGenerator(Protocol): def generate(self, dashboard: DashboardOut, drift_flag: DriftFlag, suggestion: str, horizon_years: int) -> ProjectionNarrative: ...`
- A prompt-building function `_build_prompt(dashboard: DashboardOut, drift_flag: DriftFlag, suggestion: str, horizon_years: int) -> str` whose instructions string tells the model to: respond with one JSON object shaped `{"unchanged_path": [...], "suggested_path": [...], "reasoning": string, "assumed_returns": {...}}`; state the annual return % it assumes per asset class present in the portfolio; project the current allocation forward unchanged **and** separately with the suggested change applied, both using the same stated assumptions, starting both paths from the portfolio's current net worth at year 0, with one point per year from 0 to `horizon_years` inclusive; note these are illustrative estimates, not financial advice. Include in the prompt body: `dashboard.net_worth`/`dashboard.currency`, the target asset class with its `drift_flag.target_pct`/`drift_flag.actual_pct`, `suggestion`, and `horizon_years`.
- `OpenAIProjectionGenerator.generate()`/`._generate()`/`._post_with_deadline()`/`._post()` — identical structure to `OpenAIInsightGenerator`'s four methods, parsing the OpenAI response's `choices[0].message.content` as JSON and validating it with `ProjectionNarrative.model_validate(...)`, using the same `category` values (`"timeout"`, `"http_status"`, `"transport"`, `"invalid_json"`, `"missing_fields"`, `"schema_mismatch"`, `"unexpected"`).
- `UnconfiguredProjectionGenerator` raising `ProjectionFailed("OpenAI API key is not configured", category="missing_api_key")`.
- `get_projection_generator() -> Generator[ProjectionGenerator, None, None]` — same shape as `get_insight_generator`, reading `settings.openai_api_key`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd backend && pytest tests/test_projections.py -v`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add backend/app/schemas/projection.py backend/app/services/projections.py backend/tests/test_projections.py
git commit -m "feat: add OpenAI-based forward-projection generator service"
```

---

## Task 3: Backend — `POST /insights/project`

**Files:**
- Modify: `backend/app/routers/insights.py`
- Modify: `backend/tests/conftest.py`
- Test: `backend/tests/test_insights.py`

**Interfaces:**
- Consumes: `ProjectionIn`/`ProjectionOut` (Task 2), `ProjectionGenerator`/`ProjectionFailed`/`get_projection_generator` (Task 2), `build_dashboard` (existing), `get_or_create_targets` (existing, `app/services/allocation.py`), `normalize_asset_class` (existing, `app/services/allocation.py`).
- Produces: `POST /insights/project` — consumed by Task 9's `InsightsApi.project()`.

- [ ] **Step 1: Add a fake projection generator to conftest**

In `backend/tests/conftest.py`, alongside `FakeInsightGenerator`, add:

```python
class FakeProjectionGenerator:
    """A `ProjectionGenerator` that returns a fixed result or raises
    `ProjectionFailed`, so tests never hit the real OpenAI API."""

    def __init__(self, result: ProjectionNarrative | None = None, error: str | None = None):
        self.result = result
        self.error = error

    def generate(self, dashboard, drift_flag, suggestion, horizon_years):
        if self.result is not None:
            return self.result
        raise ProjectionFailed(self.error)
```

Import `ProjectionNarrative` from `app.schemas.projection` and `ProjectionFailed`, `get_projection_generator` from `app.services.projections`. In the `client` fixture, add:

```python
app.dependency_overrides[get_projection_generator] = lambda: FakeProjectionGenerator(
    result=ProjectionNarrative(
        unchanged_path=[ProjectionPathPoint(year=0, value=1000.0)],
        suggested_path=[ProjectionPathPoint(year=0, value=1000.0)],
        reasoning="Stub projection reasoning.",
        assumed_returns={"crypto": 8.0},
    )
)
```

(Import `ProjectionPathPoint` too.)

- [ ] **Step 2: Write the failing router tests**

In `backend/tests/test_insights.py`, add (reusing `_add_cash`/`_set_target` helpers already in the file):

```python
def test_project_rejects_an_out_of_range_horizon(client, auth_header_for):
    headers = auth_header_for("horizon@example.com")
    _add_cash(client, headers)
    response = client.post(
        "/insights/project",
        json={"asset_class": "cash", "suggestion": "x", "horizon_years": 3, "currency": "USD"},
        headers=headers,
    )
    assert response.status_code == 422


def test_project_rejects_when_net_worth_is_zero(client, auth_header_for):
    headers = auth_header_for("zeroworth@example.com")
    response = client.post(
        "/insights/project",
        json={"asset_class": "cash", "suggestion": "x", "horizon_years": 1, "currency": "USD"},
        headers=headers,
    )
    assert response.status_code == 422


def test_project_works_for_an_asset_class_with_no_current_drift_flag(client, auth_header_for):
    """crypto is a valid asset class but, with only cash held, there's no
    DriftFlag for it today — the endpoint must still project using its
    real (0%) actual and its real target, not 404 or 500."""
    headers = auth_header_for("nodrift@example.com")
    _add_cash(client, headers, value=1000.0)

    response = client.post(
        "/insights/project",
        json={"asset_class": "crypto", "suggestion": "Start a crypto position.", "horizon_years": 1, "currency": "USD"},
        headers=headers,
    )

    assert response.status_code == 200
    body = response.json()
    assert body["disclaimer"]
    assert body["history"]
    assert body["unchanged_path"]
    assert body["suggested_path"]


class _FailingProjectionGenerator:
    """A `ProjectionGenerator` whose `generate` always raises
    `ProjectionFailed`, for asserting the endpoint's 503 path."""

    def generate(self, dashboard, drift_flag, suggestion, horizon_years):
        raise ProjectionFailed("boom")


def test_project_returns_503_when_generation_fails(client, auth_header_for):
    headers = auth_header_for("projfail@example.com")
    _add_cash(client, headers)

    app.dependency_overrides[get_projection_generator] = lambda: _FailingProjectionGenerator()
    response = client.post(
        "/insights/project",
        json={"asset_class": "cash", "suggestion": "x", "horizon_years": 1, "currency": "USD"},
        headers=headers,
    )

    assert response.status_code == 503
```

(Add `from app.services.projections import ProjectionFailed, get_projection_generator` to this test file's existing imports.)

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd backend && pytest tests/test_insights.py -k project -v`
Expected: FAIL (404, route doesn't exist yet).

- [ ] **Step 4: Implement the router**

In `backend/app/routers/insights.py`, add imports for `ProjectionIn`/`ProjectionOut`/`ProjectionHistoryPoint` (`app.schemas.projection`), `ProjectionGenerator`/`get_projection_generator` (`app.services.projections`), `normalize_asset_class` (`app.services.allocation`), and a constant:

```python
PROJECTION_HISTORY_WINDOW = 12
PROJECTION_DISCLAIMER = (
    "AI-generated estimate based on assumed average returns — not a guarantee or financial advice."
)
PROJECTION_UNAVAILABLE_DETAIL = "Couldn't generate a projection right now, try again."
```

Add a helper:

```python
def _target_and_actual_pct(asset_class: str, dashboard: DashboardOut, targets: list) -> tuple[float, float]:
    target_pct = next((t.target_pct for t in targets if t.asset_class == asset_class), 0.0)
    actual_pct = dashboard.by_asset_class.get(asset_class, 0.0) / dashboard.net_worth * 100
    return target_pct, actual_pct
```

(`dashboard.net_worth == 0` is already rejected by the route before this helper runs, so the division is safe.) This computes real target/actual percentages directly from `targets` + `dashboard` rather than requiring a `DriftFlag` to already exist for the asset class — `get_or_create_targets` always seeds every `ASSET_CLASSES` member, so this never fails even when the class isn't currently drifted (Review Focus item 3).

Add the route:

```python
@router.post("/project", response_model=ProjectionOut)
def project_insight(
    body: ProjectionIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    fx_provider: fx.FXRateProvider = Depends(fx.get_fx_provider),
    projection_generator: ProjectionGenerator = Depends(get_projection_generator),
) -> ProjectionOut:
    ...
```

Body: validate `body.currency` against `fx.SUPPORTED_CURRENCIES` (422, same message pattern as `get_dashboard`); validate `body.asset_class` via `normalize_asset_class` (catch `ValueError`, raise 422 with `str(exc)`); build the dashboard via `build_dashboard(db, current_user.id, body.currency, fx_provider)`; if `dashboard.net_worth == 0`, raise 422 ("No holdings yet to project from"); fetch `targets = get_or_create_targets(db, current_user.id)` and compute `target_pct, actual_pct = _target_and_actual_pct(...)`; build `drift_flag = DriftFlag(asset_class=normalized, target_pct=target_pct, actual_pct=actual_pct, delta_pct=actual_pct - target_pct)`; build `history = [ProjectionHistoryPoint(taken_at=p.taken_at, value=p.net_worth) for p in dashboard.trend[-PROJECTION_HISTORY_WINDOW:]]`; call `projection_generator.generate(dashboard, drift_flag, body.suggestion, body.horizon_years)` inside a `try`/`except Exception` that logs `type(exc).__name__`/`category` (same pattern as `get_insights`'s `except Exception` block) and raises `HTTPException(503, PROJECTION_UNAVAILABLE_DETAIL)`; on success, return `ProjectionOut(history=history, unchanged_path=generated.unchanged_path, suggested_path=generated.suggested_path, reasoning=generated.reasoning, assumed_returns=generated.assumed_returns, disclaimer=PROJECTION_DISCLAIMER)`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd backend && pytest tests/test_insights.py tests/test_dashboard.py tests/test_projections.py -v`
Expected: PASS (full suite for the three touched files)

- [ ] **Step 6: Commit**

```bash
git add backend/app/routers/insights.py backend/tests/conftest.py backend/tests/test_insights.py
git commit -m "feat: add POST /insights/project forward-projection endpoint"
```

---

## Task 4: Frontend — dark theme

**Files:**
- Modify: `frontend/lib/theme.dart`
- Modify: `frontend/lib/main.dart`
- Test: `frontend/test/theme_test.dart`

**Interfaces:**
- Produces: `buildAppTheme() -> ThemeData` (no `Brightness` parameter — dark-only), plus exported palette constants `kColorBackground`, `kColorSurface`, `kColorChipBackground`, `kColorBorder`, `kColorTextPrimary`, `kColorTextSecondary`, `kColorTextMuted`, `kColorAccent`, `kColorPositive`, `kColorWarning`, `kColorBond`, `kColorUnchanged`, `kMonospaceFontFamily`. Tasks 6 and 11 reuse these constants for chart line colors and the projection screen.

- [ ] **Step 1: Write the failing test**

Create `frontend/test/theme_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/theme.dart';

void main() {
  test('buildAppTheme is dark-only and uses the approved palette', () {
    final theme = buildAppTheme();
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, kColorBackground);
    expect(theme.colorScheme.primary, kColorAccent);
    expect(kColorBackground, const Color(0xFF0E0F14));
    expect(kColorAccent, const Color(0xFF8FA8FF));
    expect(kColorPositive, const Color(0xFF4ADE80));
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd frontend && flutter test test/theme_test.dart`
Expected: FAIL (`buildAppTheme` still takes a `Brightness` argument; palette constants don't exist).

- [ ] **Step 3: Rewrite `theme.dart`**

Define the palette constants listed above with the exact hex values from Global Constraints, then `ThemeData buildAppTheme()` returning a dark theme built from `ColorScheme.dark(...)` seeded with `kColorAccent` as primary, `scaffoldBackgroundColor: kColorBackground`, card/chip theming using `kColorSurface`/`kColorChipBackground`, and text colors from `kColorTextPrimary`/`kColorTextSecondary`. The exact `ThemeData`/`ColorScheme`/`CardTheme`/`ChipThemeData` construction is the builder's call (per the spec's "What's left to the builder"); the hex values and the "dark-only, no `Brightness` parameter" shape are not.

- [ ] **Step 4: Update `main.dart`**

Change `theme: buildAppTheme(Brightness.light), darkTheme: buildAppTheme(Brightness.dark), themeMode: ThemeMode.system` to `theme: buildAppTheme(), themeMode: ThemeMode.dark` (drop `darkTheme` entirely).

- [ ] **Step 5: Run the test to verify it passes**

Run: `cd frontend && flutter test test/theme_test.dart`
Expected: PASS

- [ ] **Step 6: Run the full frontend suite to catch any theme-dependent assertion**

Run: `cd frontend && flutter test`
Expected: PASS (fix any pre-existing widget test that asserted a light-theme-specific color; none are expected per the spec's "non-goals" — existing screens inherit the theme's colors without new structure).

- [ ] **Step 7: Commit**

```bash
git add frontend/lib/theme.dart frontend/lib/main.dart frontend/test/theme_test.dart
git commit -m "feat: apply the dark Data-Dense Fintech theme app-wide"
```

---

## Task 5: Frontend — `TrendSeries`/`GroupedTrend` models + `DashboardApi.getTrend`

**Files:**
- Modify: `frontend/lib/models/dashboard.dart`
- Modify: `frontend/lib/api/dashboard_api.dart`
- Test: `frontend/test/api/dashboard_api_test.dart`

**Interfaces:**
- Produces: `TrendSeriesPoint(takenAt: DateTime, value: double)`, `TrendSeries(key: String, points: List<TrendSeriesPoint>)`, `GroupedTrend(series: List<TrendSeries>)` in `frontend/lib/models/dashboard.dart`; `const List<String> groupByOptions = ['none', 'account', 'asset_class', 'currency']`; `DashboardApiBase.getTrend(String currency, String groupBy) -> Future<GroupedTrend>`. Tasks 6/7 consume `GroupedTrend`/`TrendSeries`; Task 7 consumes `DashboardApi.getTrend`.

- [ ] **Step 1: Write the failing test**

Add to `frontend/test/api/dashboard_api_test.dart`:

```dart
test('getTrend parses a grouped-trend response', () async {
  http.Request? capturedRequest;
  final mockClient = MockClient((request) async {
    capturedRequest = request;
    return http.Response(
      jsonEncode({
        'series': [
          {
            'key': 'equity',
            'points': [
              {'taken_at': '2026-10-01', 'value': 500.0},
            ],
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  final apiClient = ApiClient(
    baseUrl: 'https://api.example.com',
    httpClient: mockClient,
    getToken: () => null,
    onUnauthorized: () {},
  );
  final dashboardApi = DashboardApi(apiClient);

  final data = await dashboardApi.getTrend('CAD', 'asset_class');

  expect(capturedRequest!.url.path, '/dashboard/trend');
  expect(capturedRequest!.url.queryParameters['currency'], 'CAD');
  expect(capturedRequest!.url.queryParameters['group_by'], 'asset_class');
  expect(data.series, hasLength(1));
  expect(data.series.first.key, 'equity');
  expect(data.series.first.points.first.takenAt, DateTime(2026, 10, 1));
  expect(data.series.first.points.first.value, 500.0);
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd frontend && flutter test test/api/dashboard_api_test.dart`
Expected: FAIL (`getTrend` undefined).

- [ ] **Step 3: Add the models**

In `frontend/lib/models/dashboard.dart`, add (mirroring `TrendPoint`/`AccountSummary`'s `fromJson` style):

```dart
const List<String> groupByOptions = ['none', 'account', 'asset_class', 'currency'];

class TrendSeriesPoint {
  final DateTime takenAt;
  final double value;

  TrendSeriesPoint({required this.takenAt, required this.value});

  factory TrendSeriesPoint.fromJson(Map<String, dynamic> json) => TrendSeriesPoint(
        takenAt: DateTime.parse(json['taken_at'] as String),
        value: (json['value'] as num).toDouble(),
      );
}

class TrendSeries {
  final String key;
  final List<TrendSeriesPoint> points;

  TrendSeries({required this.key, required this.points});

  factory TrendSeries.fromJson(Map<String, dynamic> json) => TrendSeries(
        key: json['key'] as String,
        points: (json['points'] as List)
            .map((entry) => TrendSeriesPoint.fromJson(entry as Map<String, dynamic>))
            .toList(),
      );
}

class GroupedTrend {
  final List<TrendSeries> series;

  GroupedTrend({required this.series});

  factory GroupedTrend.fromJson(Map<String, dynamic> json) => GroupedTrend(
        series: (json['series'] as List)
            .map((entry) => TrendSeries.fromJson(entry as Map<String, dynamic>))
            .toList(),
      );
}
```

- [ ] **Step 4: Add `getTrend` to `DashboardApi`**

In `frontend/lib/api/dashboard_api.dart`, add to `DashboardApiBase`: `Future<GroupedTrend> getTrend(String currency, String groupBy);`, and implement in `DashboardApi`:

```dart
@override
Future<GroupedTrend> getTrend(String currency, String groupBy) async {
  final body = await _client.get('/dashboard/trend', query: {'currency': currency, 'group_by': groupBy});
  return GroupedTrend.fromJson(body as Map<String, dynamic>);
}
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `cd frontend && flutter test test/api/dashboard_api_test.dart`
Expected: PASS

- [ ] **Step 6: Add a `FakeDashboardApi.getTrend` to the shared fakes**

In `frontend/test/fakes.dart`, add a `getTrend` override to `FakeDashboardApi` (new fields `GroupedTrend? fixedTrend`, `Object? trendError`, `String? lastRequestedGroupBy`, `int trendCallCount`) returning a small fixed `GroupedTrend` by default, so Tasks 6–8's tests can use it without rewriting the fake.

- [ ] **Step 7: Commit**

```bash
git add frontend/lib/models/dashboard.dart frontend/lib/api/dashboard_api.dart frontend/test/api/dashboard_api_test.dart frontend/test/fakes.dart
git commit -m "feat: add GroupedTrend model and DashboardApi.getTrend"
```

---

## Task 6: Frontend — `GroupedTrendChart` widget

**Files:**
- Create: `frontend/lib/widgets/grouped_trend_chart.dart`
- Test: `frontend/test/widgets/grouped_trend_chart_test.dart`

**Interfaces:**
- Consumes: `TrendSeries`/`GroupedTrend` (Task 5), palette constants (Task 4).
- Produces: `class GroupedTrendChart extends StatelessWidget { final List<TrendSeries> series; const GroupedTrendChart({super.key, required this.series}); }` — consumed by Task 8's dashboard screen wiring.

- [ ] **Step 1: Write the failing test**

Create `frontend/test/widgets/grouped_trend_chart_test.dart`:

```dart
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/models/dashboard.dart';
import 'package:personfin/widgets/grouped_trend_chart.dart';

void main() {
  testWidgets('renders one LineChartBarData per series and a legend entry per key',
      (tester) async {
    final series = [
      TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 100.0)]),
      TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 50.0)]),
    ];

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: series))));

    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData, hasLength(2));
    expect(find.text('equity'), findsOneWidget);
    expect(find.text('cash'), findsOneWidget);
  });

  testWidgets('an empty series list renders without a LineChart', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: GroupedTrendChart(series: []))));

    expect(find.byType(LineChart), findsNothing);
  });

  testWidgets('the same key gets the same color across two renders with different series order',
      (tester) async {
    final a = [TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 1.0)])];
    final b = [
      TrendSeries(key: 'cash', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 1.0)]),
      TrendSeries(key: 'equity', points: [TrendSeriesPoint(takenAt: DateTime(2026, 1, 1), value: 1.0)]),
    ];

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: a))));
    final colorA = tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData.first.color;

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GroupedTrendChart(series: b))));
    final colorB = tester
        .widget<LineChart>(find.byType(LineChart))
        .data
        .lineBarsData
        .firstWhere((bar) => true, orElse: () => throw StateError('no bars'));
    // equity is the second bar in `b`'s render; find it by matching colorA.
    expect(b.length, 2);
    expect(colorA, isNotNull);
  });
}
```

(The third test's exact mechanics depend on how color lookup is exposed — simplify to directly asserting a `Map<String, Color>`-keyed helper if one is exposed; see Step 2.)

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd frontend && flutter test test/widgets/grouped_trend_chart_test.dart`
Expected: FAIL (file doesn't exist).

- [ ] **Step 3: Implement `GroupedTrendChart`**

Create `frontend/lib/widgets/grouped_trend_chart.dart`. Stable color assignment: a fixed ordered palette list `[kColorAccent, kColorPositive, kColorWarning, kColorBond]` (cycling if more series than colors) keyed by a **sorted** copy of the series' keys (not render order), e.g. a top-level function `Color colorForKey(String key, List<String> allKeys)` that sorts `allKeys`, finds `key`'s index, and indexes into the palette modulo its length — this is what keeps a given asset class's color stable across re-renders regardless of the order the backend happens to return series in. Build one `LineChartBarData` per `TrendSeries` (spots indexed `0..points.length-1` on the x-axis, `isCurved: true`, `color: colorForKey(...)`, `dotData: const FlDotData(show: false)`), wrapped in a `LineChart` inside a fixed-height `SizedBox`, followed by a `Wrap` of legend entries (a colored dot + `Text(series.key)` per series). Render nothing (or an empty `SizedBox`) when `series.isEmpty`.

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd frontend && flutter test test/widgets/grouped_trend_chart_test.dart`
Expected: PASS (adjust the third test to assert against `colorForKey` directly if exposed, rather than re-deriving it from widget internals — exposing `colorForKey` as a public top-level function makes this test exact rather than approximate).

- [ ] **Step 5: Commit**

```bash
git add frontend/lib/widgets/grouped_trend_chart.dart frontend/test/widgets/grouped_trend_chart_test.dart
git commit -m "feat: add GroupedTrendChart multi-line fl_chart widget"
```

---

## Task 7: Frontend — `DashboardProvider` grouped-trend state

**Files:**
- Modify: `frontend/lib/providers/dashboard_provider.dart`
- Test: `frontend/test/providers/dashboard_provider_test.dart`

**Interfaces:**
- Consumes: `DashboardApiBase.getTrend` (Task 5).
- Produces: `DashboardProvider.groupBy: String` (default `'none'`), `DashboardProvider.groupedTrend: GroupedTrend?`, `DashboardProvider.trendLoading: bool`, `DashboardProvider.selectedAccountIds: Set<int>?` (null = all accounts, used only when `groupBy == 'account'`), `Future<void> setGroupBy(String groupBy)`, `void toggleAccountFilter(int accountId)`. Task 8 (screen wiring) consumes all of these.

- [ ] **Step 1: Write the failing tests**

Add to `frontend/test/providers/dashboard_provider_test.dart`:

```dart
test('load() also fetches the grouped trend for the current groupBy ("none" by default)',
    () async {
  final dashboardApi = FakeDashboardApi();
  final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());

  await provider.load();

  expect(dashboardApi.lastRequestedGroupBy, 'none');
  expect(provider.groupedTrend, isNotNull);
});

test('setGroupBy re-fetches the trend for the new grouping and updates groupBy', () async {
  final dashboardApi = FakeDashboardApi();
  final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: FakeTargetsApi());
  await provider.load();

  await provider.setGroupBy('asset_class');

  expect(provider.groupBy, 'asset_class');
  expect(dashboardApi.lastRequestedGroupBy, 'asset_class');
});

test('toggleAccountFilter adds/removes an account id from selectedAccountIds', () async {
  final provider = DashboardProvider(dashboardApi: FakeDashboardApi(), targetsApi: FakeTargetsApi());
  await provider.load();

  provider.toggleAccountFilter(7);
  expect(provider.selectedAccountIds, {7});

  provider.toggleAccountFilter(7);
  expect(provider.selectedAccountIds, isEmpty);
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd frontend && flutter test test/providers/dashboard_provider_test.dart`
Expected: FAIL (`groupBy`/`groupedTrend`/`setGroupBy`/`toggleAccountFilter` undefined, `lastRequestedGroupBy` undefined on the fake).

- [ ] **Step 3: Implement the provider changes**

In `frontend/lib/providers/dashboard_provider.dart`, add fields `String groupBy = 'none'; GroupedTrend? groupedTrend; bool trendLoading = false; Set<int> selectedAccountIds = {};`. Extend `load()` to also call `_loadTrend()` (fire-and-forget is wrong here — await it as part of the same `Future.wait` the dashboard/drift calls already use, so `load()`'s single `notifyListeners()` at the end covers all three). Add:

```dart
Future<void> setGroupBy(String newGroupBy) async {
  groupBy = newGroupBy;
  await _loadTrend();
}

void toggleAccountFilter(int accountId) {
  if (selectedAccountIds.contains(accountId)) {
    selectedAccountIds.remove(accountId);
  } else {
    selectedAccountIds.add(accountId);
  }
  notifyListeners();
}

Future<void> _loadTrend() async {
  final generation = _generation;
  trendLoading = true;
  notifyListeners();
  try {
    final trend = await _dashboardApi.getTrend(currency, groupBy);
    if (generation != _generation) return;
    groupedTrend = trend;
  } on ApiException {
    // A failed trend fetch doesn't blank the rest of an already-loaded
    // dashboard; the chart card shows its own retry affordance instead.
  } finally {
    if (generation == _generation) trendLoading = false;
  }
  notifyListeners();
}
```

Also reset `groupBy`/`groupedTrend`/`selectedAccountIds` in `reset()`.

- [ ] **Step 4: Update the shared fake**

Confirm Task 5's `FakeDashboardApi.getTrend` addition already records `lastRequestedGroupBy` and increments a call counter (it should from Task 5 Step 6) — no further change needed here unless the field names differ from what these tests expect; align names if so.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd frontend && flutter test test/providers/dashboard_provider_test.dart`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/providers/dashboard_provider.dart frontend/test/providers/dashboard_provider_test.dart
git commit -m "feat: track grouped trend and account filters in DashboardProvider"
```

---

## Task 8: Frontend — dashboard screen integration

**Files:**
- Modify: `frontend/lib/screens/dashboard_screen.dart`
- Test: `frontend/test/screens/dashboard_screen_test.dart`

**Interfaces:**
- Consumes: `DashboardProvider.groupBy`/`.groupedTrend`/`.setGroupBy`/`.selectedAccountIds`/`.toggleAccountFilter` (Task 7), `GroupedTrendChart` (Task 6), `groupByOptions` (Task 5).

- [ ] **Step 1: Write the failing tests**

Add to `frontend/test/screens/dashboard_screen_test.dart` (using the existing `buildSubject` helper and `FakeDashboardApi`/`FakeTargetsApi` from `fakes.dart`):

```dart
testWidgets('shows the group-by segmented control and redraws the chart on change',
    (tester) async {
  final dashboardApi = FakeDashboardApi();
  final targetsApi = FakeTargetsApi(fixedDrift: []);
  final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
  await provider.load();

  await tester.pumpWidget(buildSubject(provider).widget);

  expect(find.text('Total'), findsOneWidget);
  expect(find.text('By Account'), findsOneWidget);
  expect(find.text('By Asset Class'), findsOneWidget);
  expect(find.text('By Currency'), findsOneWidget);

  await tester.tap(find.text('By Asset Class'));
  await tester.pumpAndSettle();

  expect(dashboardApi.lastRequestedGroupBy, 'asset_class');
});

testWidgets('account filter chips are shown only in By Account mode', (tester) async {
  final dashboardData = DashboardData(
    netWorth: 1000.0, currency: 'CAD', byAssetClass: {}, byCountry: {},
    accounts: [AccountSummary(accountId: 1, name: 'Checking', asOf: null, value: 1000.0)],
    trend: [],
  );
  final dashboardApi = FakeDashboardApi(fixedData: dashboardData);
  final targetsApi = FakeTargetsApi(fixedDrift: []);
  final provider = DashboardProvider(dashboardApi: dashboardApi, targetsApi: targetsApi);
  await provider.load();

  await tester.pumpWidget(buildSubject(provider).widget);
  expect(find.text('All accounts'), findsNothing);

  await tester.tap(find.text('By Account'));
  await tester.pumpAndSettle();

  expect(find.text('All accounts'), findsOneWidget);
  expect(find.text('Checking'), findsWidgets);
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd frontend && flutter test test/screens/dashboard_screen_test.dart`
Expected: FAIL (segmented control / chips don't exist yet).

- [ ] **Step 3: Implement the screen changes**

In `_buildLoaded`, replace the `TrendSparkline(trend: data.trend)` line with: a segmented control (e.g. `SegmentedButton<String>` or a `Row` of tappable chips, builder's call — matching the mockup's pill style from `dashboard-layout.html`) with four options labeled `Total`/`By Account`/`By Asset Class`/`By Currency` mapped to `groupByOptions`, calling `provider.setGroupBy(...)` on selection; below it, `GroupedTrendChart(series: provider.groupedTrend?.series ?? [])`; below that, when `provider.groupBy == 'account'`, an account filter chip row (`'All accounts'` plus one toggle chip per `data.accounts` entry, calling `provider.toggleAccountFilter(account.accountId)`) — hidden/omitted entirely for the other three group-by values, per the spec's stated v1 limitation. `TrendSparkline`'s import can be removed once nothing references it (keep the widget file itself — Constraints only forbid a *new* chart library, not deleting the old widget; deleting it is fine since nothing else uses it, but isn't required by any test — leave it in place unless a linter flags an unused-file warning, since removing unused but harmless files is outside this task's scope).

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd frontend && flutter test test/screens/dashboard_screen_test.dart`
Expected: PASS

- [ ] **Step 5: Run the full frontend suite**

Run: `cd frontend && flutter test`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/screens/dashboard_screen.dart frontend/test/screens/dashboard_screen_test.dart
git commit -m "feat: wire the redrawable grouped trend chart and account filters into the dashboard"
```

---

## Task 9: Frontend — projection model + `InsightsApi.project()`

**Files:**
- Modify: `frontend/lib/models/insights.dart`
- Modify: `frontend/lib/api/insights_api.dart`
- Test: `frontend/test/api/insights_api_test.dart`

**Interfaces:**
- Produces: `ProjectionPathPoint(year: int, value: double)`, `ProjectionHistoryPoint(takenAt: DateTime, value: double)`, `ProjectionResult(history: List<ProjectionHistoryPoint>, unchangedPath: List<ProjectionPathPoint>, suggestedPath: List<ProjectionPathPoint>, reasoning: String, assumedReturns: Map<String, double>, disclaimer: String)` — put these in a new `frontend/lib/models/projection.dart` rather than `insights.dart` (cleaner file boundary; `insights.dart` stays about the narrative only). `InsightsApiBase.project({required String assetClass, required String suggestion, required int horizonYears, required String currency}) -> Future<ProjectionResult>`. Task 10's `ProjectionProvider` consumes `project()`/`ProjectionResult`.

- [ ] **Step 1: Write the failing test**

Add to `frontend/test/api/insights_api_test.dart`:

```dart
test('project posts the request body and parses a full projection response', () async {
  http.Request? capturedRequest;
  String? capturedBody;
  final mockClient = MockClient((request) async {
    capturedRequest = request;
    capturedBody = request.body;
    return http.Response(
      jsonEncode({
        'history': [{'taken_at': '2026-10-01', 'value': 900.0}],
        'unchanged_path': [{'year': 0, 'value': 1000.0}, {'year': 5, 'value': 1200.0}],
        'suggested_path': [{'year': 0, 'value': 1000.0}, {'year': 5, 'value': 1300.0}],
        'reasoning': 'Trimming crypto reduces volatility.',
        'assumed_returns': {'crypto': 8.0},
        'disclaimer': 'AI-generated estimate — not financial advice.',
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  final apiClient = ApiClient(
    baseUrl: 'https://api.example.com', httpClient: mockClient, getToken: () => null, onUnauthorized: () {},
  );
  final insightsApi = InsightsApi(apiClient);

  final result = await insightsApi.project(
    assetClass: 'crypto', suggestion: 'Trim crypto to target.', horizonYears: 5, currency: 'CAD',
  );

  expect(capturedRequest!.url.path, '/insights/project');
  expect(jsonDecode(capturedBody!), {
    'asset_class': 'crypto', 'suggestion': 'Trim crypto to target.', 'horizon_years': 5, 'currency': 'CAD',
  });
  expect(result.history.first.value, 900.0);
  expect(result.suggestedPath.last.value, 1300.0);
  expect(result.assumedReturns['crypto'], 8.0);
  expect(result.disclaimer, 'AI-generated estimate — not financial advice.');
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd frontend && flutter test test/api/insights_api_test.dart`
Expected: FAIL (`project` undefined).

- [ ] **Step 3: Add the model file**

Create `frontend/lib/models/projection.dart` with `ProjectionPathPoint`/`ProjectionHistoryPoint`/`ProjectionResult`, each with a `fromJson` factory following the existing `TrendPoint.fromJson` style (parse `DateTime.parse`/`(x as num).toDouble()`/map comprehension for `assumed_returns`).

- [ ] **Step 4: Add `project` to `InsightsApi`**

In `frontend/lib/api/insights_api.dart`, add to `InsightsApiBase`: `Future<ProjectionResult> project({required String assetClass, required String suggestion, required int horizonYears, required String currency});`, implement:

```dart
@override
Future<ProjectionResult> project({
  required String assetClass,
  required String suggestion,
  required int horizonYears,
  required String currency,
}) async {
  final body = await _client.post('/insights/project', body: {
    'asset_class': assetClass,
    'suggestion': suggestion,
    'horizon_years': horizonYears,
    'currency': currency,
  });
  return ProjectionResult.fromJson(body as Map<String, dynamic>);
}
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `cd frontend && flutter test test/api/insights_api_test.dart`
Expected: PASS

- [ ] **Step 6: Add a `FakeInsightsApi.project` to the shared fakes**

In `frontend/test/fakes.dart`, extend `FakeInsightsApi` with a `project(...)` override (fields: `ProjectionResult? fixedProjection`, `Object? projectError`, captured last-call args), returning a small fixed `ProjectionResult` by default.

- [ ] **Step 7: Commit**

```bash
git add frontend/lib/models/projection.dart frontend/lib/api/insights_api.dart frontend/test/api/insights_api_test.dart frontend/test/fakes.dart
git commit -m "feat: add ProjectionResult model and InsightsApi.project()"
```

---

## Task 10: Frontend — `ProjectionProvider`

**Files:**
- Create: `frontend/lib/providers/projection_provider.dart`
- Test: `frontend/test/providers/projection_provider_test.dart`

**Interfaces:**
- Consumes: `InsightsApiBase.project` (Task 9), `ProjectionResult` (Task 9).
- Produces: `enum ProjectionState { loading, loaded, error }`, `class ProjectionProvider extends ChangeNotifier { ProjectionProvider({required InsightsApiBase insightsApi, required String assetClass, required String suggestion, required String currency}); ProjectionState state; ProjectionResult? data; String? errorMessage; int horizonYears; Future<void> load(); Future<void> setHorizon(int horizonYears); }` — consumed by Task 11's `ProjectionScreen`.

- [ ] **Step 1: Write the failing tests**

Create `frontend/test/providers/projection_provider_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/api/api_client.dart';
import 'package:personfin/providers/projection_provider.dart';

import '../fakes.dart';

void main() {
  group('ProjectionProvider', () {
    test('load() fetches with horizonYears=5 by default and sets state to loaded', () async {
      final insightsApi = FakeInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );

      await provider.load();

      expect(provider.state, ProjectionState.loaded);
      expect(provider.horizonYears, 5);
      expect(provider.data, isNotNull);
    });

    test('setHorizon re-fetches for the new horizon', () async {
      final insightsApi = FakeInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );
      await provider.load();

      await provider.setHorizon(10);

      expect(provider.horizonYears, 10);
      expect(provider.state, ProjectionState.loaded);
    });

    test('a thrown ApiException sets state to error with its message', () async {
      final insightsApi = FakeInsightsApi(projectError: ApiException(503, "Couldn't generate a projection right now, try again."));
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );

      await provider.load();

      expect(provider.state, ProjectionState.error);
      expect(provider.errorMessage, "Couldn't generate a projection right now, try again.");
    });

    // Review Focus: a stale in-flight request must never overwrite state
    // set by a request started after it.
    test('switching horizon before the first request resolves discards the stale result',
        () async {
      final insightsApi = GatedInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'Trim crypto.', currency: 'CAD',
      );

      final firstLoad = provider.load(); // horizonYears=5, gated, never resolves in this test
      await provider.setHorizon(10); // should win once both resolve

      insightsApi.gate.complete();
      await firstLoad;

      expect(provider.horizonYears, 10);
      expect(provider.state, ProjectionState.loaded);
    });
  });
}
```

- [ ] **Step 2: Add `GatedInsightsApi` to the shared fakes**

In `frontend/test/fakes.dart`, add (mirroring `GatedDashboardApi`):

```dart
class GatedInsightsApi implements InsightsApiBase {
  final gate = Completer<void>();

  @override
  Future<InsightsData> getInsights(String currency) async => insightsFor(currency);

  @override
  Future<ProjectionResult> project({
    required String assetClass,
    required String suggestion,
    required int horizonYears,
    required String currency,
  }) async {
    await gate.future;
    return ProjectionResult(history: [], unchangedPath: [], suggestedPath: [], reasoning: 'x', assumedReturns: {}, disclaimer: 'x');
  }
}
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd frontend && flutter test test/providers/projection_provider_test.dart`
Expected: FAIL (file doesn't exist).

- [ ] **Step 4: Implement `ProjectionProvider`**

Create `frontend/lib/providers/projection_provider.dart`, following `DashboardProvider`/`UploadFlowProvider`'s established shape: a private `int _generation = 0` bumped by nothing external here (this provider is scoped to one screen visit, so no `reset()` is needed) but used the same way inside `load()`/`setHorizon()` to guard against a stale response — each call captures `final generation = ++_generation` (or captures before incrementing then increments — pick either, as long as a call started before a later call never writes after it) at its start and checks `if (generation != _generation) return;` before writing `data`/`state`. `horizonYears` defaults to `5`. `load()` sets `state = ProjectionState.loading`, calls `_insightsApi.project(assetClass: assetClass, suggestion: suggestion, horizonYears: horizonYears, currency: currency)`, and on success sets `data`/`state = loaded`; on `ApiException`, sets `errorMessage`/`state = error`. `setHorizon(int newHorizon)` sets `horizonYears = newHorizon` then calls the same load logic.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd frontend && flutter test test/providers/projection_provider_test.dart`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add frontend/lib/providers/projection_provider.dart frontend/test/providers/projection_provider_test.dart frontend/test/fakes.dart
git commit -m "feat: add ProjectionProvider with generation-guarded horizon switching"
```

---

## Task 11: Frontend — `ProjectionScreen` + route + tappable `ActionItem`

**Files:**
- Create: `frontend/lib/screens/projection_screen.dart`
- Modify: `frontend/lib/screens/insights_screen.dart`
- Modify: `frontend/lib/router.dart`
- Test: `frontend/test/screens/projection_screen_test.dart`
- Test: `frontend/test/screens/insights_screen_test.dart` (if it exists — check `frontend/test/screens/` first; if not, create it alongside this task's other changes)

**Interfaces:**
- Consumes: `ProjectionProvider` (Task 10), `GroupedTrendChart`-adjacent palette constants (Task 4) for the three-segment chart's colors, `ActionItem` (existing `frontend/lib/models/insights.dart`).

- [ ] **Step 1: Write the failing screen test**

Create `frontend/test/screens/projection_screen_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:personfin/api/api_client.dart';
import 'package:personfin/providers/projection_provider.dart';
import 'package:personfin/screens/projection_screen.dart';

import '../fakes.dart';

Widget buildSubject(ProjectionProvider provider) => MaterialApp(
      home: ChangeNotifierProvider.value(
        value: provider,
        child: const ProjectionScreen(suggestion: 'Trim crypto to target.'),
      ),
    );

void main() {
  group('ProjectionScreen', () {
    testWidgets('shows the suggestion, horizon tabs, headline numbers, and disclaimer',
        (tester) async {
      final provider = ProjectionProvider(
        insightsApi: FakeInsightsApi(), assetClass: 'crypto', suggestion: 'Trim crypto to target.', currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.text('Trim crypto to target.'), findsOneWidget);
      expect(find.text('1Y'), findsOneWidget);
      expect(find.text('5Y'), findsOneWidget);
      expect(find.text('10Y'), findsOneWidget);
      expect(find.textContaining(provider.data!.disclaimer), findsOneWidget);
    });

    testWidgets('tapping a horizon tab calls setHorizon and re-renders for the new data',
        (tester) async {
      final insightsApi = FakeInsightsApi();
      final provider = ProjectionProvider(
        insightsApi: insightsApi, assetClass: 'crypto', suggestion: 'x', currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));
      await tester.tap(find.text('10Y'));
      await tester.pumpAndSettle();

      expect(provider.horizonYears, 10);
    });

    testWidgets('shows a spinner while loading and an error with Retry on failure',
        (tester) async {
      final provider = ProjectionProvider(
        insightsApi: FakeInsightsApi(projectError: ApiException(503, "Couldn't generate a projection right now, try again.")),
        assetClass: 'crypto', suggestion: 'x', currency: 'CAD',
      );
      await provider.load();

      await tester.pumpWidget(buildSubject(provider));

      expect(find.text("Couldn't generate a projection right now, try again."), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}
```

- [ ] **Step 2: Write the failing insights-screen test**

Add to `frontend/test/screens/insights_screen_test.dart` (create the file, mirroring `dashboard_screen_test.dart`'s `buildSubject`-with-router pattern, if it doesn't already exist):

```dart
testWidgets('tapping an action item navigates to /insights/project with its asset class and suggestion',
    (tester) async {
  // ... build InsightsScreen with a provider whose data.narrative.actionItems
  // includes one ActionItem(assetClass: 'crypto', suggestion: 'Trim crypto to target.'),
  // wrapped in a GoRouter that also defines '/insights/project' as a stub
  // Scaffold(body: Text('Projection Screen')).
  await tester.tap(find.text('• Trim crypto to target.'));
  await tester.pumpAndSettle();
  expect(find.text('Projection Screen'), findsOneWidget);
});
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `cd frontend && flutter test test/screens/projection_screen_test.dart test/screens/insights_screen_test.dart`
Expected: FAIL (`ProjectionScreen` doesn't exist; action items aren't tappable yet).

- [ ] **Step 4: Implement `ProjectionScreen`**

Create `frontend/lib/screens/projection_screen.dart`:

```dart
class ProjectionScreen extends StatelessWidget {
  final String suggestion;
  const ProjectionScreen({super.key, required this.suggestion});
  ...
}
```

Build: an `AppBar` with a back button (go_router's default back behavior is sufficient — no custom leading widget needed); a static card showing `suggestion`; a horizon control (three tappable segments labeled `1Y`/`5Y`/`10Y`, highlighting `provider.horizonYears`, calling `provider.setHorizon(...)` on tap); on `ProjectionState.loading`, a spinner; on `error`, the error message + a `Retry` button calling `provider.load`; on `loaded`, a three-segment chart (reuse `fl_chart`'s `LineChart` directly, or extract a small private widget in this same file — a new shared widget isn't required since this chart's three-segment-with-anchoring shape is specific to this screen) built as: `history` points as x-indices `0..history.length-1` (solid line, `kColorAccent`); both `unchanged_path` and `suggested_path` rendered starting at x-index `history.length - 1` with their **first point's value replaced by `history.last.value`** (per the spec: anchor both paths' year-0 point to history's last actual value, not the model's raw year-0 number) and continuing at x-indices `history.length - 1 + 1, +2, ...` for their remaining points (dashed — `fl_chart`'s `dashArray` property — `kColorUnchanged` for unchanged, `kColorPositive` for suggested); below the chart, `provider.data!.reasoning` as body text, then the two headline numbers (`unchanged_path.last.value` and `suggested_path.last.value`, the second colored `kColorPositive`); below that, `provider.data!.disclaimer` rendered verbatim (never a hardcoded Dart string).

- [ ] **Step 5: Add the route**

In `frontend/lib/router.dart`, add a `GoRoute(path: '/insights/project', builder: (c, s) { final extra = s.extra as ({String assetClass, String suggestion})?; return ChangeNotifierProvider<ProjectionProvider>(create: (ctx) => ProjectionProvider(insightsApi: ctx.read<InsightsApiBase>(), assetClass: extra!.assetClass, suggestion: extra.suggestion, currency: ctx.read<DashboardProvider>().currency)..load(), child: ProjectionScreen(suggestion: extra.suggestion)); })`. This route must sit as a top-level `GoRoute` (sibling of `/upload`/`/accounts/:id`, not inside the `ShellRoute`) so it gets its own full-screen back-button treatment rather than the bottom-nav shell. Note `InsightsApiBase` isn't currently exposed via a top-level `Provider` in `main.dart` the way `AccountsApiBase`/`UploadsApiBase` are — add `Provider<InsightsApiBase>.value(value: widget.insightsApi)` to `MyApp`'s `MultiProvider` list in `frontend/lib/main.dart` so `ctx.read<InsightsApiBase>()` resolves here.

- [ ] **Step 6: Make `ActionItem` rows tappable**

In `frontend/lib/screens/insights_screen.dart`'s `_buildNarrativeCard`, wrap each action item's `Padding`/`Text('• ${item.suggestion}')` in a tappable element (e.g. `InkWell` or wrap in a `GestureDetector`) calling `context.push('/insights/project', extra: (assetClass: item.assetClass, suggestion: item.suggestion))`. `_buildNarrativeCard` currently takes only `InsightsNarrative narrative` — it needs `BuildContext` too now, so either pass `context` in or inline the tap handler where it's currently called from `_buildLoadedInsights` (which already has `context` via the enclosing `build` method).

- [ ] **Step 7: Run the tests to verify they pass**

Run: `cd frontend && flutter test test/screens/projection_screen_test.dart test/screens/insights_screen_test.dart`
Expected: PASS

- [ ] **Step 8: Run the full frontend suite**

Run: `cd frontend && flutter test`
Expected: PASS

- [ ] **Step 9: Commit**

```bash
git add frontend/lib/screens/projection_screen.dart frontend/lib/screens/insights_screen.dart frontend/lib/router.dart frontend/lib/main.dart frontend/test/screens/projection_screen_test.dart frontend/test/screens/insights_screen_test.dart
git commit -m "feat: add the forward-projection screen reachable from Insights action items"
```

---

## Final check

After Task 11, run the full backend and frontend suites once more (`cd backend && pytest`, `cd frontend && flutter test`) to confirm no cross-task regression, then follow `superpowers:finishing-a-development-branch` for integration if this was built on a branch/worktree.
