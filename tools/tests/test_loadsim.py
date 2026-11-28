import json

import loadsim


def test_small_run_completes_every_request(fast_mock, tmp_path, capsys):
    out_file = tmp_path / "summary.json"
    code = loadsim.main(["--base-url", fast_mock.base_url, "--count", "5", "--rate", "50", "--speed", "20",
                         "--seed", "11", "--poll-interval", "0.05", "--timeout", "90", "--json-out", str(out_file)])
    text = capsys.readouterr().out
    assert code == 0, text
    s = json.loads(out_file.read_text())
    assert s["completed"] == 5
    assert s["outcomes"] == {"completed": 5}
    assert s["sim_speed"] == 20
    assert s["latency_ms"]["p50"] > 0 and s["latency_ms"]["max"] >= s["latency_ms"]["p95"] >= s["latency_ms"]["p50"]
    assert s["dispatch_to_handover_sim_s"]["n"] == 5
    assert s["dispatch_to_handover_sim_s"]["p50"] > 0
    # Sim seconds are wall seconds times the speed.
    assert abs(s["dispatch_to_handover_sim_s"]["max"] - 20 * s["dispatch_to_handover_wall_s"]["max"]) < 1e-6
    assert s["ws_events"].get("snapshot") == 1 and s["ws_events"].get("request", 0) > 0
    assert not s["ws_error"]
    for needle in ("requests completed", "queued (waiting_for_unit)", "p50", "p95", "WebSocket events by type"):
        assert needle in text


def test_more_emergencies_than_units_queue_and_still_finish(fast_mock, tmp_path):
    out_file = tmp_path / "summary.json"
    code = loadsim.main(["--base-url", fast_mock.base_url, "--count", "18", "--rate", "200", "--speed", "20",
                         "--seed", "5", "--poll-interval", "0.05", "--timeout", "120", "--json-out", str(out_file)])
    s = json.loads(out_file.read_text())
    assert code == 0, s
    assert s["completed"] + s["outcomes"].get("no_suitable_hospital", 0) == 18
    assert s["queued"] > 0, "15 units (3 busy) cannot take 18 simultaneous calls without queueing"
    assert s["queued_completed"] > 0


def test_unreachable_server_exits_2(capsys):
    assert loadsim.main(["--base-url", "http://127.0.0.1:9", "--count", "1", "--http-timeout", "1"]) == 2
    assert "cannot reach" in capsys.readouterr().err


def test_bad_arguments_exit_2(capsys):
    assert loadsim.main(["--count", "0"]) == 2
