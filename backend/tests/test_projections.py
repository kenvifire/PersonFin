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


def _dashboard_with_allocation():
    return DashboardOut(
        net_worth=1000.0,
        currency="USD",
        by_asset_class={"equity": 800.0, "bond": 200.0},
        by_country={},
        accounts=[],
        trend=[],
    )


def _drift_flag():
    return DriftFlag(asset_class="crypto", target_pct=10.0, actual_pct=16.0, delta_pct=6.0)


def test_openai_projection_generator_prompt_includes_full_allocation_breakdown():
    # Review Focus (Finding 3): the prompt must carry the user's full
    # by_asset_class breakdown, not just the one target asset class named
    # in the drift flag — otherwise the model has no idea what "project
    # the current allocation forward unchanged" even means for every other
    # asset class in the portfolio.
    captured_requests = []

    def handler(request):
        captured_requests.append(request)
        body = {"choices": [{"message": {"content": json.dumps({
            "unchanged_path": [{"year": 0, "value": 1000.0}],
            "suggested_path": [{"year": 0, "value": 1000.0}],
            "reasoning": "x",
            "assumed_returns": {},
        })}}]}
        return httpx.Response(200, json=body)

    client = httpx.Client(transport=httpx.MockTransport(handler))
    generator = OpenAIProjectionGenerator(api_key="k", client=client)

    generator.generate(
        dashboard=_dashboard_with_allocation(),
        drift_flag=_drift_flag(),
        suggestion="Trim crypto to target.",
        horizon_years=5,
    )

    assert len(captured_requests) == 1
    payload = json.loads(captured_requests[0].content)
    prompt = payload["messages"][0]["content"]
    assert "equity" in prompt
    assert "800.0" in prompt or "800.00" in prompt
    assert "bond" in prompt
    assert "200.0" in prompt or "200.00" in prompt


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
