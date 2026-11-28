import pytest

import check_contract
from mock_server import MockNexusServer

FAST = ["--poll-interval", "0.05", "--lifecycle-timeout", "90"]


def run(srv, *extra):
    return check_contract.main(["--base-url", srv.base_url, *FAST, *extra])


def test_conforming_server_passes_including_lifecycle(mock, capsys):
    code = run(mock)
    out = capsys.readouterr().out
    assert code == 0, out
    assert "0 failed" in out and "OK:" in out


@pytest.mark.parametrize("fault,expected", [
    ("bad_state", "amb"),                      # ambulance state outside the enum
    ("no_conflict", "POST dispatch twice"),    # second dispatch should be a 409
    ("bad_order", "ranked suitable first"),    # matches must come best first
])
def test_each_fault_is_detected(fault, expected, capsys):
    with MockNexusServer(seed=3, tick_interval=0.02, faults={fault}) as srv:
        code = run(srv, "--no-lifecycle")
    out = capsys.readouterr().out
    assert code == 1, out
    assert "FAIL" in out and expected in out


def test_unreachable_server_exits_2(capsys):
    code = check_contract.main(["--base-url", "http://127.0.0.1:9", "--http-timeout", "1"])
    assert code == 2
    assert "cannot reach" in capsys.readouterr().err


def test_skip_inferred_marks_checks_as_skipped(mock, capsys):
    code = run(mock, "--no-lifecycle", "--skip-inferred", "-v")
    out = capsys.readouterr().out
    assert code == 0
    assert "SKIP" in out and "inferred check skipped" in out


def test_wrong_ws_path_is_reported_not_crashed(mock, capsys):
    code = run(mock, "--no-lifecycle", "--ws-url", mock.base_url.replace("http", "ws") + "/nope")
    out = capsys.readouterr().out
    assert code == 1
    assert "WebSocket" in out
