#!/usr/bin/env python3
"""Fail if a migration creates a public table, view or callable function that
scripts/smoke/targets.txt does not list, so the production smoke test can't
silently skip a new object.

    python3 scripts/smoke/check-targets.py [MIGRATIONS_DIR] [TARGETS]

Fix a failure by regenerating targets.txt from a schema dump
(scripts/smoke/gen-targets.py) that includes the new migration.
"""
import glob
import re
import sys

mig_dir = sys.argv[1] if len(sys.argv) > 1 else "supabase/migrations"
targets_path = sys.argv[2] if len(sys.argv) > 2 else "scripts/smoke/targets.txt"

listed = set()
for line in open(targets_path):
    parts = line.split()
    if len(parts) >= 2 and parts[0] in ("table", "view", "rpc"):
        listed.add(parts[1])

OBJ = re.compile(
    r"\bcreate\s+(?:or\s+replace\s+)?"
    r"(materialized\s+view|view|table\s+if\s+not\s+exists|table|function)\s+"
    r'(?:"?(\w+)"?\s*\.\s*)?"?(\w+)"?',
    re.I)


def strip_comments(sql):
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    sql = re.sub(r"--[^\n]*", " ", sql)
    return re.sub(r"'(?:[^']|'')*'", "''", sql)  # and string literals


missing = []
for path in sorted(glob.glob(f"{mig_dir}/*.sql")):
    sql = strip_comments(open(path).read())
    for m in OBJ.finditer(sql):
        schema, name = (m.group(2) or "public").lower(), m.group(3)
        if schema != "public" or name in listed:
            continue
        if m.group(1).lower() == "function":
            # Trigger functions can't be called over the API.
            ret = re.match(r'\s*\(.*?\)\s*returns\s+"?(\w+)', sql[m.end():], re.I | re.S)
            if ret and ret.group(1).lower() == "trigger":
                continue
        missing.append(f"{path}: {name}")

if missing:
    print("Not in scripts/smoke/targets.txt (regenerate it with scripts/smoke/gen-targets.py):")
    print("\n".join(sorted(set(missing))))
    sys.exit(1)
print(f"targets.txt covers every public object created in {mig_dir}/")
