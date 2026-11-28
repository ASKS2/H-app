"""Hospital matching analysis.

Lays a grid of patient points over the Delhi demo area, creates one request per
(point, condition), reads ``GET /requests/{id}/matches`` for each, and writes
``out/matching_report.md`` and ``out/matching_report.csv`` answering:

  * which hospital wins for each condition,
  * how often each hospital wins overall,
  * how often no hospital is suitable at all.

"Wins" means the first *suitable* match (right specialty and a free bed), i.e. the hospital
the apps would recommend. When nothing is suitable there is no winner.

WARNING: creating a request is the only way to get matches, so this leaves
``grid * grid * 7`` undispatched requests behind on the server. Use a development instance.
No plotting libraries are used; the report is plain Markdown tables.

    python matching_report.py --base-url http://localhost:8080 --grid 6
"""

from __future__ import annotations

import argparse
import asyncio
import csv
import sys
from collections import Counter
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import httpx

from nexus_common import CONDITIONS, DEFAULT_BASE_URL, LAT_MAX, LAT_MIN, LNG_MAX, LNG_MIN, Api

DEFAULT_OUT_DIR = Path(__file__).resolve().parent / "out"
CSV_COLUMNS = ["lat", "lng", "condition", "winner_id", "winner_name", "winner_score", "winner_eta_min",
               "runner_up_id", "runner_up_score", "suitable_count", "no_suitable"]


@dataclass
class Row:
    lat: float
    lng: float
    condition: str
    winner_id: str
    winner_name: str
    winner_score: float | None
    winner_eta_min: float | None
    runner_up_id: str
    runner_up_score: float | None
    suitable_count: int

    @property
    def no_suitable(self) -> bool:
        return not self.winner_id

    def csv(self) -> list[Any]:
        f = lambda v, nd: "" if v is None else round(v, nd)  # noqa: E731
        return [round(self.lat, 5), round(self.lng, 5), self.condition, self.winner_id, self.winner_name,
                f(self.winner_score, 4), f(self.winner_eta_min, 2), self.runner_up_id,
                f(self.runner_up_score, 4), self.suitable_count, int(self.no_suitable)]


def grid_points(n: int) -> list[tuple[float, float]]:
    """``n`` x ``n`` points covering the Delhi box, edges included (n=1 gives the centre)."""
    def axis(lo: float, hi: float) -> list[float]:
        return [(lo + hi) / 2] if n == 1 else [lo + (hi - lo) * i / (n - 1) for i in range(n)]
    return [(lat, lng) for lat in axis(LAT_MIN, LAT_MAX) for lng in axis(LNG_MIN, LNG_MAX)]


def row_from_matches(lat: float, lng: float, condition: str, matches: list[dict], names: dict[str, str]) -> Row:
    suitable = [m for m in matches if m["suitable"]]
    win = suitable[0] if suitable else None
    runner = suitable[1] if len(suitable) > 1 else None
    return Row(lat, lng, condition,
               win["hospital_id"] if win else "", names.get(win["hospital_id"], "") if win else "",
               win["score"] if win else None, win["eta_seconds"] / 60 if win else None,
               runner["hospital_id"] if runner else "", runner["score"] if runner else None, len(suitable))


async def collect(api: Api, points: list[tuple[float, float]], conditions: list[str],
                  names: dict[str, str], concurrency: int) -> list[Row]:
    sem = asyncio.Semaphore(concurrency)

    async def one(lat: float, lng: float, condition: str) -> Row:
        async with sem:
            created = await api.post("/requests", {
                "patient_name": "matching-report", "condition": condition, "severity": "stable",
                "notes": "matching_report.py probe (never dispatched)", "lat": lat, "lng": lng})
            if created.status != 201:
                raise RuntimeError(f"POST /requests -> {created.status}: {created.body}")
            m = await api.get(f"/requests/{created.body['id']}/matches")
            if not m.ok:
                raise RuntimeError(f"GET matches -> {m.status}: {m.body}")
            return row_from_matches(lat, lng, condition, m.body, names)

    return list(await asyncio.gather(*(one(la, ln, c) for la, ln in points for c in conditions)))


# ------------------------------------------------------------------ analysis
def analyse(rows: list[Row], hospitals: list[dict], conditions: list[str]) -> dict[str, Any]:
    wins: dict[str, Counter] = {c: Counter() for c in conditions}
    none: Counter = Counter()
    totals: Counter = Counter()
    for r in rows:
        totals[r.condition] += 1
        if r.no_suitable:
            none[r.condition] += 1
        else:
            wins[r.condition][r.winner_id] += 1
    overall: Counter = Counter()
    for c in conditions:
        overall.update(wins[c])
    return {"wins": wins, "none": none, "totals": totals, "overall": overall,
            "total": len(rows), "none_total": sum(none.values()),
            "never_wins": [h["id"] for h in hospitals if overall[h["id"]] == 0]}


def pct(n: int, d: int) -> str:
    return f"{100 * n / d:.1f}%" if d else "-"


def render_markdown(rows: list[Row], hospitals: list[dict], conditions: list[str], a: dict[str, Any],
                    meta: dict[str, Any]) -> str:
    name = {h["id"]: h["name"] for h in hospitals}
    total, n_points = a["total"], a["total"] // max(1, len(conditions))
    out: list[str] = []
    w = out.append
    w("# Nexus hospital matching report\n")
    w(f"Generated {meta['generated']} from `{meta['base_url']}`. "
      f"Grid {meta['grid']} x {meta['grid']} = {n_points} patient points over lat {LAT_MIN}-{LAT_MAX}, "
      f"lng {LNG_MIN}-{LNG_MAX}, times {len(conditions)} conditions = **{total} match lookups**.\n")
    w("A hospital *wins* when it is the first **suitable** match (supports the condition and has a free bed). "
      "`other` is supported everywhere. Severity does not affect matching.\n")

    w("## Which hospital wins per condition\n")
    w("| Condition | Top winner | Wins | Runner-up winner | Wins | No suitable hospital |")
    w("|---|---|---|---|---|---|")
    for c in conditions:
        ranked = a["wins"][c].most_common()
        t = a["totals"][c]
        top = f"{name[ranked[0][0]]} (`{ranked[0][0]}`)" if ranked else "-"
        top_n = f"{ranked[0][1]} ({pct(ranked[0][1], t)})" if ranked else "-"
        sec = f"{name[ranked[1][0]]} (`{ranked[1][0]}`)" if len(ranked) > 1 else "-"
        sec_n = f"{ranked[1][1]} ({pct(ranked[1][1], t)})" if len(ranked) > 1 else "-"
        w(f"| {c} | {top} | {top_n} | {sec} | {sec_n} | {a['none'][c]} ({pct(a['none'][c], t)}) |")

    w("\n## Wins by hospital and condition\n")
    w("Number of grid points where the hospital ranks first, per condition.\n")
    w("| Hospital | " + " | ".join(conditions) + " | Total | Share of all lookups |")
    w("|---|" + "---|" * (len(conditions) + 2))
    for h in sorted(hospitals, key=lambda h: -a["overall"][h["id"]]):
        cells = [str(a["wins"][c][h["id"]]) for c in conditions]
        w(f"| {h['name']} (`{h['id']}`) | " + " | ".join(cells) +
          f" | {a['overall'][h['id']]} | {pct(a['overall'][h['id']], total)} |")
    w(f"| *No suitable hospital* | " + " | ".join(str(a["none"][c]) for c in conditions) +
      f" | {a['none_total']} | {pct(a['none_total'], total)} |")

    w("\n## How often each hospital wins overall\n")
    w("| Rank | Hospital | Wins | Share |")
    w("|---|---|---|---|")
    for i, (hid, n) in enumerate(a["overall"].most_common(), 1):
        w(f"| {i} | {name[hid]} (`{hid}`) | {n} | {pct(n, total)} |")
    if a["never_wins"]:
        w("\nNever the first choice anywhere on this grid: " +
          ", ".join(f"{name[h]} (`{h}`)" for h in a["never_wins"]) + ".")
    else:
        w("\nEvery hospital wins at least once on this grid.")

    w("\n## How often no hospital is suitable\n")
    w(f"**{a['none_total']} of {total} lookups ({pct(a['none_total'], total)})** had no suitable hospital "
      "(no hospital with the specialty and a free bed).")
    if a["none_total"]:
        for c in conditions:
            if a["none"][c]:
                w(f"- {c}: {a['none'][c]} of {a['totals'][c]}")
    else:
        w("With the bed counts below every condition has at least one hospital with a free bed. "
          "Drain beds with `PATCH /hospitals/{id}/beds` and re-run to see the no-suitable case.")

    w("\n## Hospitals and beds at the time of the run\n")
    w("| Hospital | Free beds | Capacity | Specialties |")
    w("|---|---|---|---|")
    for h in hospitals:
        w(f"| {h['name']} (`{h['id']}`) | {h['free_beds']} | {h['capacity']} | {', '.join(h['specialties'])} |")
    if meta.get("beds_changed"):
        w("\n> Free-bed counts changed while the report ran (bed drift or other clients), "
          "so lookups made at different moments may see different beds.")
    w("\nRaw per-point results are in `matching_report.csv`.\n")
    return "\n".join(out)


def write_outputs(rows: list[Row], md: str, out_dir: Path) -> tuple[Path, Path]:
    out_dir.mkdir(parents=True, exist_ok=True)
    md_path, csv_path = out_dir / "matching_report.md", out_dir / "matching_report.csv"
    md_path.write_text(md, encoding="utf-8", newline="\n")
    with csv_path.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.writer(fh)
        writer.writerow(CSV_COLUMNS)
        writer.writerows(r.csv() for r in rows)
    return md_path, csv_path


async def run(args: argparse.Namespace) -> int:
    conditions = args.conditions or CONDITIONS
    async with Api(args.base_url, timeout=args.http_timeout) as api:
        try:
            hosp = await api.get("/hospitals")
        except httpx.HTTPError as exc:
            print(f"ERROR cannot reach {args.base_url}: {type(exc).__name__}: {exc}", file=sys.stderr)
            return 2
        if not hosp.ok or not isinstance(hosp.body, list):
            print(f"ERROR GET /hospitals -> {hosp.status}: {hosp.body}", file=sys.stderr)
            return 2
        hospitals = hosp.body
        names = {h["id"]: h["name"] for h in hospitals}
        points = grid_points(args.grid)
        print(f"matching_report: {len(points)} points x {len(conditions)} conditions = "
              f"{len(points) * len(conditions)} lookups against {args.base_url}")
        try:
            rows = await collect(api, points, conditions, names, args.concurrency)
        except (RuntimeError, httpx.HTTPError) as exc:
            print(f"ERROR {exc}", file=sys.stderr)
            return 1
        after = await api.get("/hospitals")
    beds_changed = after.ok and [h["free_beds"] for h in after.body] != [h["free_beds"] for h in hospitals]
    a = analyse(rows, hospitals, conditions)
    meta = {"generated": datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC"), "base_url": args.base_url,
            "grid": args.grid, "beds_changed": beds_changed}
    md_path, csv_path = write_outputs(rows, render_markdown(rows, hospitals, conditions, a, meta), Path(args.out_dir))
    print(f"wrote {md_path}\nwrote {csv_path}")
    print(f"no suitable hospital in {a['none_total']} of {a['total']} lookups; "
          f"top overall winner: {a['overall'].most_common(1)[0][0] if a['overall'] else '-'}")
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Analyse Nexus hospital matching over a grid of Delhi points. "
                                            "Creates probe requests on the server; use a dev instance.")
    p.add_argument("--base-url", default=DEFAULT_BASE_URL)
    p.add_argument("--grid", type=int, default=6, help="points per side of the lat/lng grid (default 6 = 36 points)")
    p.add_argument("--condition", dest="conditions", action="append", choices=CONDITIONS,
                   help="limit to these conditions (repeatable); default all seven")
    p.add_argument("--concurrency", type=int, default=16)
    p.add_argument("--out-dir", default=str(DEFAULT_OUT_DIR), help="default: tools/out")
    p.add_argument("--http-timeout", type=float, default=30.0)
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.grid < 1:
        print("--grid must be >= 1", file=sys.stderr)
        return 2
    return asyncio.run(run(args))


if __name__ == "__main__":
    raise SystemExit(main())
