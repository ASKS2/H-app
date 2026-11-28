"""Shared fixtures. Every test talks to a mock server on 127.0.0.1 with an ephemeral port;
nothing leaves the machine and no real Nexus server is needed."""

import pytest

from mock_server import MockNexusServer


@pytest.fixture
def mock():
    """A fresh mock server whose simulation runs ~12x faster than real time."""
    with MockNexusServer(seed=3, tick_interval=0.02) as srv:
        yield srv


@pytest.fixture
def fast_mock():
    """Even faster ticks, for tests that need whole trips to finish quickly."""
    with MockNexusServer(seed=3, tick_interval=0.01) as srv:
        yield srv
