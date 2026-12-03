import datetime as dt

import pytest

from bahn_pulse.cost.report import growth_per_day, project


def test_project_flat_run_rate_only():
    p = project(run_rate_usd_per_day=0.5, growth_gb_per_day=0, days_left=100)
    assert p.flat_usd == 50.0
    assert p.storage_growth_usd == 0.0
    assert p.total_usd == 50.0


def test_project_storage_growth_is_triangular():
    # 3 GB/day for 30 days at $0.03/GB-month: day d's data is billed (30 - d) days
    p = project(0, growth_gb_per_day=3, days_left=30, price_gb_month=0.03)
    assert p.storage_growth_usd == pytest.approx(3 * 0.03 / 30 * 30 * 29 / 2, abs=0.01)


def test_growth_per_day_is_the_slope_of_the_last_four_points():
    d = dt.date(2026, 11, 28)
    series = [(d + dt.timedelta(days=i), g) for i, g in enumerate([1.0, 5.0, 6.0, 7.5, 9.0, 10.0])]
    assert growth_per_day(series) == pytest.approx((10.0 - 6.0) / 3)


def test_growth_per_day_spreads_a_backfilled_bucket_over_the_project():
    series = [(dt.date(2026, 12, 1), 0.0), (dt.date(2026, 12, 2), 9.0)]
    assert growth_per_day(series, today=dt.date(2026, 12, 3)) == pytest.approx(1.0)
    assert growth_per_day([]) == 0.0
