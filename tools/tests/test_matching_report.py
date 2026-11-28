import csv

import httpx

import matching_report as mr
from nexus_common import CONDITIONS, api_url

HOSPITALS = [
    {"id": "a", "name": "Alpha", "specialties": ["cardiac"], "capacity": 10, "free_beds": 5},
    {"id": "b", "name": "Beta", "specialties": ["cardiac", "burns"], "capacity": 10, "free_beds": 5},
    {"id": "c", "name": "Gamma", "specialties": ["trauma"], "capacity": 10, "free_beds": 0},
]


def match(hid, score, suitable=True, eta=600.0):
    return {"hospital_id": hid, "score": score, "suitable": suitable, "eta_seconds": eta}


def test_grid_points():
    assert len(mr.grid_points(1)) == 1
    pts = mr.grid_points(3)
    assert len(pts) == 9
    assert min(p[0] for p in pts) == 28.50 and max(p[0] for p in pts) == 28.70
    assert min(p[1] for p in pts) == 77.10 and max(p[1] for p in pts) == 77.30


def test_winner_is_first_suitable_not_first_listed():
    names = {"a": "Alpha", "b": "Beta", "c": "Gamma"}
    row = mr.row_from_matches(28.6, 77.2, "cardiac",
                              [match("a", 0.9), match("b", 0.8), match("c", 0.3, suitable=False)], names)
    assert (row.winner_id, row.runner_up_id, row.suitable_count, row.no_suitable) == ("a", "b", 2, False)
    none = mr.row_from_matches(28.6, 77.2, "burns", [match("a", 0.5, suitable=False)], names)
    assert none.no_suitable and none.winner_id == "" and none.suitable_count == 0


def test_analyse_counts_wins_and_gaps():
    names = {h["id"]: h["name"] for h in HOSPITALS}
    rows = [
        mr.row_from_matches(1, 1, "cardiac", [match("a", 0.9), match("b", 0.8)], names),
        mr.row_from_matches(1, 2, "cardiac", [match("b", 0.9), match("a", 0.8)], names),
        mr.row_from_matches(1, 3, "cardiac", [match("a", 0.9)], names),
        mr.row_from_matches(1, 4, "burns", [match("b", 0.9, suitable=False)], names),
    ]
    a = mr.analyse(rows, HOSPITALS, ["cardiac", "burns"])
    assert a["wins"]["cardiac"] == {"a": 2, "b": 1}
    assert a["none"]["burns"] == 1 and a["none_total"] == 1 and a["total"] == 4
    assert a["never_wins"] == ["c"]
    md = mr.render_markdown(rows, HOSPITALS, ["cardiac", "burns"], a,
                            {"generated": "now", "base_url": "x", "grid": 2})
    assert "Never the first choice" in md and "Gamma" in md
    assert "1 of 4 lookups (25.0%)" in md


def test_end_to_end_against_mock(mock, tmp_path, capsys):
    code = mr.main(["--base-url", mock.base_url, "--grid", "3", "--out-dir", str(tmp_path)])
    assert code == 0, capsys.readouterr()
    md = (tmp_path / "matching_report.md").read_text(encoding="utf-8")
    for heading in ("## Which hospital wins per condition", "## Wins by hospital and condition",
                    "## How often each hospital wins overall", "## How often no hospital is suitable"):
        assert heading in md
    for cond in CONDITIONS:
        assert f"| {cond} |" in md
    with (tmp_path / "matching_report.csv").open(encoding="utf-8", newline="") as fh:
        rows = list(csv.DictReader(fh))
    assert len(rows) == 9 * len(CONDITIONS)
    assert set(r["condition"] for r in rows) == set(CONDITIONS)
    assert all(r["winner_id"] for r in rows)  # seeded beds leave every condition coverable


def test_no_suitable_hospital_is_reported(mock, tmp_path):
    # Drain every hospital that handles burns; burns then has nowhere to go.
    with httpx.Client(base_url=api_url(mock.base_url)) as c:
        for h in c.get("/hospitals").json():
            if "burns" in h["specialties"]:
                c.patch(f"/hospitals/{h['id']}/beds", json={"delta": -1000})
    assert mr.main(["--base-url", mock.base_url, "--grid", "2", "--condition", "burns", "--condition", "other",
                    "--out-dir", str(tmp_path)]) == 0
    with (tmp_path / "matching_report.csv").open(encoding="utf-8", newline="") as fh:
        rows = list(csv.DictReader(fh))
    burns = [r for r in rows if r["condition"] == "burns"]
    assert len(burns) == 4 and all(r["no_suitable"] == "1" and r["winner_id"] == "" for r in burns)
    assert all(r["no_suitable"] == "0" for r in rows if r["condition"] == "other")
    md = (tmp_path / "matching_report.md").read_text(encoding="utf-8")
    assert "**4 of 8 lookups (50.0%)** had no suitable hospital" in md


def test_unreachable_server_exits_2(tmp_path, capsys):
    assert mr.main(["--base-url", "http://127.0.0.1:9", "--http-timeout", "1", "--out-dir", str(tmp_path)]) == 2
