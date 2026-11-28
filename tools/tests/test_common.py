import pytest

from nexus_common import api_url, eta_seconds, haversine_m, percentile, ws_url


def test_haversine_known_distance():
    # One degree of latitude is about 111.19 km on a 6,371 km sphere.
    assert haversine_m(28.0, 77.0, 29.0, 77.0) == pytest.approx(111_194.9, abs=1.0)
    assert haversine_m(28.6, 77.2, 28.6, 77.2) == 0.0


def test_eta_uses_road_factor_and_30kmh():
    # 1 km straight line -> 1.4 km by road at 30 km/h = 168 s.
    assert eta_seconds(1000) == pytest.approx(168.0)


def test_percentile():
    assert percentile([], 95) == 0.0
    assert percentile([5.0], 50) == 5.0
    assert percentile([1, 2, 3, 4], 50) == pytest.approx(2.5)
    assert percentile(list(range(101)), 95) == pytest.approx(95.0)
    assert percentile([3, 1, 2], 100) == 3


def test_urls():
    assert api_url("http://x:8080/") == "http://x:8080/api/v1"
    assert ws_url("http://x:8080") == "ws://x:8080/api/v1/ws"
    assert ws_url("https://x") == "wss://x/api/v1/ws"
    assert ws_url("http://x", "ws://other/ws") == "ws://other/ws"
