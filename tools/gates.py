"""Check all twelve mandatory gates and requirement evidence before release."""
import argparse
import hashlib
from pathlib import Path
import sys

if __package__:
    from .audit import ROOT, GATES, audit, check, local_file, parse_json
else:
    from audit import ROOT, GATES, audit, check, local_file, parse_json


def inspect(root, records):
    check(isinstance(records, dict) and set(records) == GATES, "expected exactly G01 through G12")
    blocked = []
    for key in sorted(GATES):
        record = records[key]
        check(isinstance(record, dict), f"invalid {key} record")
        status = record.get("status")
        # Each gate is mandatory. Exclusions for individual optional capabilities
        # are reviewed at the requirement level, never for an entire gate.
        check(status in ("PASS", "FAIL", "NOT RUN", "BLOCKED"), f"invalid {key} status")
        if status != "PASS":
            reason = record.get("reason")
            check(isinstance(reason, str) and reason.strip(), f"missing {key} reason")
            blocked.append(f"{key} {status} — {reason}")
            continue
        for field in ("command", "environment", "reviewer", "artifact", "sha256"):
            value = record.get(field)
            check(isinstance(value, str) and value.strip(), f"missing {key} {field}")
        name = Path(record["artifact"])
        check(not name.is_absolute() and ".." not in name.parts, f"invalid {key} artifact")
        path = local_file(root, name)
        check(hashlib.sha256(path.read_bytes()).hexdigest() == record["sha256"],
              f"stale {key} artifact")
    return blocked


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--status", action="store_true", help="validate inventory and report blockers")
    args = parser.parse_args()
    records = parse_json((ROOT / "docs/acceptance/gates.json").read_text())
    problems = inspect(ROOT, records)
    for message in problems:
        print(message)
    if args.status:
        print("Inventory only. No release approval.")
        return
    check(not problems, f"release blocked by {len(problems)} mandatory gates")
    audit(release=True)
    print("Evidence checks passed. Independent release review still required.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(str(error))
