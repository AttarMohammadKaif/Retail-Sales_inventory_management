"""Loads the named reports from sql/06_reports.sql and runs them."""
from .config import SQL_DIR
from .db import connect


def load_reports() -> dict:
    text = (SQL_DIR / "06_reports.sql").read_text(encoding="utf-8")
    reports, current = {}, None
    for line in text.splitlines():
        if line.startswith("-- name:"):
            key = line.split(":", 1)[1].strip()
            current = {"title": key, "lines": []}
            reports[key] = current
        elif line.startswith("-- title:") and current is not None:
            current["title"] = line.split(":", 1)[1].strip()
        elif current is not None:
            current["lines"].append(line)
    for r in reports.values():
        r["sql"] = "\n".join(r.pop("lines")).strip().rstrip(";")
    return reports


def run_report(key: str):
    reports = load_reports()
    if key not in reports:
        raise KeyError(f"Unknown report '{key}'. Available: {', '.join(reports)}")
    conn = connect()
    try:
        cur = conn.cursor(dictionary=True)
        cur.execute(reports[key]["sql"])
        return reports[key]["title"], cur.fetchall()
    finally:
        conn.close()
