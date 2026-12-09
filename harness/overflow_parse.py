"""满后连写夹具日志解析：两档溢出纪律的轴向、翻面一致性与政策对照。"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"
POLICIES = ROOT / "harness" / "policies"

AXES = ("pop_continue", "level_frozen")


def _log_text() -> str:
    path = RUNS / "overflow.log"
    return path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""


def policy_axes(slug: str) -> dict:
    """Expected axis values for one discipline (ovf_continue / ovf_lock)."""
    path = POLICIES / slug / "axes.txt"
    axes: dict[str, str] = {}
    if path.is_file():
        for ln in path.read_text(encoding="utf-8").splitlines():
            ln = ln.strip()
            if not ln or ln.startswith("#"):
                continue
            parts = ln.split()
            if len(parts) == 2:
                axes[parts[0]] = parts[1]
    return axes


def banner() -> str:
    text = _log_text()
    if "OVERFLOW_PASS" in text:
        return "OVERFLOW_PASS"
    if "OVERFLOW_FAIL" in text:
        return "OVERFLOW_FAIL"
    return "无"


def _kv_rows(tag: str) -> list[dict]:
    rows: list[dict] = []
    for ln in _log_text().splitlines():
        ln = ln.strip()
        if not ln.startswith(tag):
            continue
        kv: dict[str, str] = {}
        for tok in ln.split()[1:]:
            if "=" in tok:
                key, val = tok.split("=", 1)
                kv[key] = val
        rows.append(kv)
    return rows


def axis_rows() -> list[dict]:
    want = {"phase", "inst", "lock"} | set(AXES)
    return [r for r in _kv_rows("OVF_AXIS") if want <= set(r)]


def indep_rows() -> list[dict]:
    return [r for r in _kv_rows("OVF_INDEP") if {"phase", "ok"} <= set(r)]


def row_matches_policy(row: dict) -> bool:
    pol = policy_axes("ovf_lock" if row.get("lock") == "1" else "ovf_continue")
    return bool(pol) and all(row.get(k) == v for k, v in pol.items())


def flip_ok() -> bool:
    """翻面后同一队列的锁队与否、能否续弹、长度冻结必须一起对调。"""
    by_inst: dict[str, list[dict]] = {}
    for row in axis_rows():
        by_inst.setdefault(row["inst"], []).append(row)
    if len(by_inst) < 2:
        return False
    for rows in by_inst.values():
        if len(rows) < 2:
            return False
        first, second = rows[0], rows[1]
        for key in ("lock",) + AXES:
            if first.get(key) == second.get(key):
                return False
    return True


def consistent() -> bool:
    """对拍与总评共用同一把尺：夹具过、轴向合政策、翻面相反、甲乙互不拖累。"""
    rows = axis_rows()
    if banner() != "OVERFLOW_PASS" or not rows:
        return False
    if not all(row_matches_policy(r) for r in rows):
        return False
    if not flip_ok():
        return False
    indep = indep_rows()
    return bool(indep) and all(r.get("ok") == "1" for r in indep)
