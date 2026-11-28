"""Connection helpers, transaction context manager and a DELIMITER-aware SQL runner."""
from contextlib import contextmanager
from pathlib import Path

import mysql.connector

from .config import SQL_DIR, get_config

INIT_FILES = ["01_schema.sql", "02_triggers.sql", "03_indexes.sql", "04_views.sql"]
SEED_FILES = ["05_seed_data.sql"]


def connect(database: bool = True):
    cfg = get_config()
    params = {
        "host": cfg["host"], "port": cfg["port"],
        "user": cfg["user"], "password": cfg["password"],
        "charset": "utf8mb4", "autocommit": False,
    }
    if database:
        params["database"] = cfg["database"]
    return mysql.connector.connect(**params)


@contextmanager
def transaction():
    """Yield a connection inside one transaction: COMMIT on success, ROLLBACK on any error."""
    conn = connect()
    try:
        conn.start_transaction()
        yield conn
        conn.commit()
    except BaseException:
        conn.rollback()
        raise
    finally:
        conn.close()


def _strip_inline_comment(line: str) -> str:
    """Cut a trailing '-- comment' that is not inside a quoted string."""
    quote = None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in ("'", '"', "`"):
            quote = ch
        elif ch == "-" and line.startswith("-- ", i):
            return line[:i].rstrip()
    return line


def split_statements(script: str) -> list[str]:
    """Split a .sql script into statements, honouring `DELIMITER` lines (for triggers)."""
    delimiter, statements, buf = ";", [], []
    for line in script.splitlines():
        stripped = line.strip()
        if stripped.upper().startswith("DELIMITER "):
            delimiter = stripped.split(None, 1)[1].strip()
            continue
        if not stripped or stripped.startswith("--"):
            continue
        line = _strip_inline_comment(line)
        stripped = line.strip()
        buf.append(line)
        if stripped.endswith(delimiter):
            stmt = "\n".join(buf).rstrip()
            stmt = stmt[: -len(delimiter)].rstrip()
            if stmt:
                statements.append(stmt)
            buf = []
    leftover = "\n".join(buf).strip()
    if leftover:
        statements.append(leftover)
    return statements


def run_script(conn, script: str) -> int:
    cur = conn.cursor()
    statements = split_statements(script)
    for stmt in statements:
        cur.execute(stmt)
    conn.commit()
    cur.close()
    return len(statements)


def run_sql_file(conn, filename: str) -> int:
    return run_script(conn, (Path(SQL_DIR) / filename).read_text(encoding="utf-8"))


def init_database(seed: bool = True) -> None:
    """Create the database, schema, triggers, indexes, views (and optionally sample data)."""
    name = get_config()["database"]
    admin = connect(database=False)
    cur = admin.cursor()
    cur.execute(f"CREATE DATABASE IF NOT EXISTS `{name}` "
                "CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci")
    cur.close()
    admin.close()

    conn = connect()
    try:
        for f in INIT_FILES + (SEED_FILES if seed else []):
            n = run_sql_file(conn, f)
            print(f"  ran {f:<22} ({n} statements)")
    finally:
        conn.close()


def drop_database() -> None:
    name = get_config()["database"]
    admin = connect(database=False)
    cur = admin.cursor()
    cur.execute(f"DROP DATABASE IF EXISTS `{name}`")
    cur.close()
    admin.close()
