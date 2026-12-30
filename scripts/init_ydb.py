"""Create the guestbook table in Yandex Managed Service for YDB."""

from __future__ import annotations

import os
import sys

import ydb

DDL = """
CREATE TABLE IF NOT EXISTS messages (
    id Utf8,
    author Utf8,
    text Utf8,
    created_at Timestamp,
    PRIMARY KEY (id)
);
"""


def main() -> int:
    """Apply the schema and print the current row count."""
    endpoint = os.environ.get("YDB_ENDPOINT", "").strip()
    database = os.environ.get("YDB_DATABASE", "").strip()
    token = os.environ.get("YDB_TOKEN", "").strip()

    missing = [
        name
        for name, value in (
            ("YDB_ENDPOINT", endpoint),
            ("YDB_DATABASE", database),
            ("YDB_TOKEN", token),
        )
        if not value
    ]
    if missing:
        print(f"Missing required environment variables: {', '.join(missing)}", file=sys.stderr)
        return 2

    driver = ydb.Driver(
        endpoint=endpoint,
        database=database,
        credentials=ydb.AccessTokenCredentials(token),
    )
    try:
        driver.wait(fail_fast=True, timeout=15)
        pool = ydb.QuerySessionPool(driver)
        pool.execute_with_retries(DDL)
        result_sets = pool.execute_with_retries("SELECT COUNT(*) AS count FROM messages;")
        rows = result_sets[0].rows if result_sets else []
        count = rows[0].count if rows else 0
        print(f"YDB schema is ready: table messages exists (rows: {count})")
        return 0
    except Exception as exc:  # noqa: BLE001 - CLI should print a clear error
        print(f"Failed to initialize YDB schema: {exc}", file=sys.stderr)
        return 1
    finally:
        try:
            driver.stop()
        except Exception:  # noqa: BLE001 - best-effort shutdown
            pass


if __name__ == "__main__":
    raise SystemExit(main())
