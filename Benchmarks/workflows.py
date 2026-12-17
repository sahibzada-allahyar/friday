"""Check the offline Mac workflow catalogue or show one app's proposed cases."""

import argparse
import csv
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).with_name("Workflows")
PILOT = {"finder", "safari", "textedit", "preview", "notes", "slack", "codex-app"}
EFFECTS = {"open", "switch", "find", "guide", "draft", "delegate", "block"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(name, columns):
    with (ROOT / name).open(encoding="utf-8", newline="") as file:
        rows = csv.DictReader(file, delimiter="\t")
        require(rows.fieldnames == columns.split(), f"{name} has unexpected columns")
        for line, row in enumerate(rows, 2):
            require(None not in row and all(v and v.strip() for v in row.values()),
                    f"{name} line {line} has extra or missing fields")
            yield row


def catalogue():
    apps = {}
    for row in read("apps.tsv", "app name alias category batch availability bundle_hint version installs_90d reference"):
        key = row["app"]
        require(key not in apps, f"Duplicate app {key}")
        require(row["reference"].startswith("https://"), f"{key} needs a reference")
        require(row["availability"] in {"macOS", "cask", "deprecated"}, f"{key} unknown source")
        mac = row["availability"] == "macOS"
        require(row["installs_90d"] == "-" if mac else row["installs_90d"].isdigit(),
                f"{key} invalid install count")
        apps[key] = row
    require({k for k, v in apps.items() if v["batch"] == "pilot"} == PILOT, "Pilot changed")
    require(Counter(a["batch"] for a in apps.values()) == {"pilot": 7, "next": 18, "transfer": 75},
            "Expected batches of 7, 18 and 75 apps")

    flows = {key: [] for key in apps}
    ids, requests = set(), set()
    for row in read("flows.tsv", "id app effect request start route proof stop status"):
        case, key, effect = row["id"], row["app"], row["effect"]
        request = row["request"].casefold()
        require(key in apps and case.startswith(key + "-"), f"{case} has invalid app {key}")
        require(case not in ids and request not in requests, f"{case} duplicates an ID or request")
        require(effect in EFFECTS and " > " in row["route"], f"{case} needs a valid effect and route")
        require(row["status"] == "proposed", f"{case} belongs in the separate trial results")
        if key == "system-settings":
            require(effect == "block", f"{case} requires handoff")
        if effect in {"draft", "delegate"}:
            destination = row["route"].split(" > ")[-1]
            require(destination == "Takeoff preview" or destination.startswith("ask for "),
                    f"{case} must end in a local preview or question")
        ids.add(case)
        requests.add(request)
        flows[key].append(row)
    for key, cases in flows.items():
        require(2 <= len(cases) <= 3, f"{key} needs two or three cases")
    return apps, flows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--check", action="store_true")
    action.add_argument("--pilot", action="store_true")
    action.add_argument("app", nargs="?", help="Exact app name, alias or ID")
    args = parser.parse_args()
    try:
        apps, flows = catalogue()
    except ValueError as error:
        parser.error(str(error))
    if args.check:
        total = sum(map(len, flows.values()))
        print(f"{len(apps)} apps, {total} proposed workflows. Data checks passed. No desktop actions.")
        return
    if args.pilot:
        for key, app in apps.items():
            if key in PILOT:
                print(app["name"], "·", ", ".join(c["effect"] for c in flows[key]))
        return
    matches = [k for k, a in apps.items() if args.app.casefold() in
               {k.casefold(), a["name"].casefold(), a["alias"].casefold()}]
    if len(matches) != 1:
        parser.error("Use an exact, unique name or ID from apps.tsv")
    key = matches[0]
    app = apps[key]
    print(f"{app['name']} · {app['batch']} · {app['reference']}")
    for row in flows[key]:
        print(f"\n{row['id']} · {row['effect']} · {row['status']}\n  “{row['request']}”")
        for field in ("start", "route", "proof", "stop"):
            print(f"  {field.title():6} {row[field]}")


if __name__ == "__main__":
    main()
