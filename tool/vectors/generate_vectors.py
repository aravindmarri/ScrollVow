#!/usr/bin/env python3
"""Generates the shared test vectors in test_vectors/.

ScrollVow implements its schedule and strict-mode rules twice: once in Swift
(ios/Shared/Sources/ScrollVowCore - the enforcing implementation) and once in
Dart (lib/features/... - used for previews, the weekly timeline and the debug
bridge). Two implementations of one rule set drift apart unless something
holds them together, so both test suites replay the JSON files written by this
script, and this script is a third, deliberately simple, implementation of the
same rules.

Run from the repository root:

    python tool/vectors/generate_vectors.py

Only the standard library is used. The output is deterministic; commit it.
"""
from __future__ import annotations

import json
import os
from typing import Any

DAY = 1440
WEEK = 10080
ALL_DAYS = 0b1111111
WEEKDAYS = 0b0011111
WEEKEND = 0b1100000
MON, TUE, WED, THU, FRI, SAT, SUN = (1 << i for i in range(7))

MAX_SCHEDULES = 16
MAX_WINDOWS = 8
MIN_WINDOW = 15
MAX_ACTIVITIES = 20
MAX_NAME = 40
MIN_COOLDOWN = 60
MAX_COOLDOWN = 7 * 24 * 60
PIN_RECOVERY_MIN = 72 * 60
KINDS = ["office", "sleep", "study", "gym", "custom"]


class Invalid(Exception):
    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


# --------------------------------------------------------------------------
# Reference implementation
# --------------------------------------------------------------------------
def hm(hour: int, minute: int = 0) -> int:
    return hour * 60 + minute


def window(mask: int, start: int, end: int) -> dict[str, int]:
    return {"weekdayMask": mask, "startMinute": start, "endMinute": end}


def schedule(sid: str, name: str, kind: str, windows: list[dict], enabled: bool = True) -> dict:
    return {"id": sid, "name": name, "kind": kind, "isEnabled": enabled, "windows": windows}


def policy(schedules: list[dict], *, activated: bool = True, strict: bool = True,
           cooldown: int = 1440, deny: bool = False) -> dict:
    return {
        "activated": activated,
        "strictMode": strict,
        "cooldownMinutes": cooldown,
        "denyAppRemoval": deny,
        "schedules": schedules,
    }


def duration(w: dict) -> int:
    raw = (w["endMinute"] - w["startMinute"]) % DAY
    return DAY if raw == 0 else raw


def coverage(windows: list[dict]) -> list[bool]:
    bits = [False] * WEEK
    for w in windows:
        for day in range(7):
            if w["weekdayMask"] & (1 << day):
                start = day * DAY + w["startMinute"]
                for offset in range(duration(w)):
                    bits[(start + offset) % WEEK] = True
    return bits


def policy_coverage(p: dict) -> list[bool]:
    windows = [w for s in p["schedules"] if s["isEnabled"] for w in s["windows"]]
    return coverage(windows)


def minutes_until_change(bits: list[bool], minute: int) -> int | None:
    state = bits[minute % WEEK]
    for offset in range(1, WEEK + 1):
        if bits[(minute + offset) % WEEK] != state:
            return offset
    return None


def validate_window(w: dict) -> None:
    if w["weekdayMask"] == 0:
        raise Invalid("no_weekdays")
    if not 0 < w["weekdayMask"] <= ALL_DAYS:
        raise Invalid("invalid_weekday_mask")
    if not (0 <= w["startMinute"] < DAY and 0 <= w["endMinute"] < DAY):
        raise Invalid("invalid_time")
    if duration(w) < MIN_WINDOW:
        raise Invalid("window_too_short")


def validate_schedule(s: dict) -> None:
    if not s["id"] or len(s["id"]) > 64:
        raise Invalid("invalid_identifier")
    name = s["name"].strip()
    if not name:
        raise Invalid("empty_name")
    if len(name) > MAX_NAME:
        raise Invalid("name_too_long")
    if not s["windows"]:
        raise Invalid("no_windows")
    if len(s["windows"]) > MAX_WINDOWS:
        raise Invalid("too_many_windows")
    for w in s["windows"]:
        validate_window(w)


def monitored(w: dict) -> tuple[int, int]:
    if duration(w) == DAY:
        return (w["startMinute"], (w["startMinute"] + DAY - 1) % DAY)
    return (w["startMinute"], w["endMinute"])


def plan(p: dict) -> list[str]:
    pairs = sorted({monitored(w) for s in p["schedules"] if s["isEnabled"] for w in s["windows"]})
    return [f"sv.w.{start:04d}.{end:04d}" for start, end in pairs]


def validate_policy(p: dict) -> None:
    if len(p["schedules"]) > MAX_SCHEDULES:
        raise Invalid("too_many_schedules")
    if len({s["id"] for s in p["schedules"]}) != len(p["schedules"]):
        raise Invalid("duplicate_schedule_id")
    for s in p["schedules"]:
        validate_schedule(s)
    if not MIN_COOLDOWN <= p["cooldownMinutes"] <= MAX_COOLDOWN:
        raise Invalid("cooldown_out_of_range")
    if len(plan(p)) > MAX_ACTIVITIES:
        raise Invalid("too_many_activities")


def applying(op: dict, p: dict) -> dict:
    nxt = json.loads(json.dumps(p))
    kind = op["kind"]
    if kind == "upsertSchedule":
        s = op.get("schedule")
        if s is None:
            raise Invalid("missing_payload")
        s = dict(s)
        s["name"] = s["name"].strip()
        validate_schedule(s)
        for index, existing in enumerate(nxt["schedules"]):
            if existing["id"] == s["id"]:
                nxt["schedules"][index] = s
                break
        else:
            nxt["schedules"].append(s)
    elif kind == "deleteSchedule":
        sid = op.get("scheduleId")
        if sid is None:
            raise Invalid("missing_payload")
        if not any(s["id"] == sid for s in nxt["schedules"]):
            raise Invalid("schedule_not_found")
        nxt["schedules"] = [s for s in nxt["schedules"] if s["id"] != sid]
    elif kind == "setStrictMode":
        if op.get("boolValue") is None:
            raise Invalid("missing_payload")
        nxt["strictMode"] = op["boolValue"]
    elif kind == "setCooldownMinutes":
        if op.get("intValue") is None:
            raise Invalid("missing_payload")
        if not MIN_COOLDOWN <= op["intValue"] <= MAX_COOLDOWN:
            raise Invalid("cooldown_out_of_range")
        nxt["cooldownMinutes"] = op["intValue"]
    elif kind == "setDenyAppRemoval":
        if op.get("boolValue") is None:
            raise Invalid("missing_payload")
        nxt["denyAppRemoval"] = op["boolValue"]
    elif kind in ("replaceSelection", "removeAccountabilityPin"):
        pass
    else:
        raise AssertionError(kind)
    validate_policy(nxt)
    return nxt


def assess(op: dict, p: dict, selection_reduces: bool) -> dict[str, Any]:
    nxt = applying(op, p)
    reasons: list[str] = []
    removed = 0
    kind = op["kind"]
    if kind in ("upsertSchedule", "deleteSchedule"):
        before, after = policy_coverage(p), policy_coverage(nxt)
        removed = sum(1 for i in range(WEEK) if before[i] and not after[i])
        if removed > 0:
            reasons.append("coverageReduced")
    elif kind == "setStrictMode":
        if p["strictMode"] and not nxt["strictMode"]:
            reasons.append("strictModeDisabled")
    elif kind == "setCooldownMinutes":
        if nxt["cooldownMinutes"] < p["cooldownMinutes"]:
            reasons.append("cooldownShortened")
    elif kind == "setDenyAppRemoval":
        if p["denyAppRemoval"] and not nxt["denyAppRemoval"]:
            reasons.append("removalGuardDisabled")
    elif kind == "replaceSelection":
        if selection_reduces:
            reasons.append("selectionReduced")
    elif kind == "removeAccountabilityPin":
        reasons.append("accountabilityPinRemoved")

    delay = 0
    if p["activated"]:
        if kind == "removeAccountabilityPin" and op.get("boolValue") is True:
            delay = max(p["cooldownMinutes"], PIN_RECOVERY_MIN) * 60
        elif reasons and p["strictMode"]:
            delay = p["cooldownMinutes"] * 60
    return {"reasons": reasons, "removedMinutesPerWeek": removed, "delaySeconds": delay}


def evaluate(p: dict, minute: int) -> dict[str, Any]:
    inactive = {
        "activeKinds": [], "activeScheduleNames": [], "minutesUntilRelease": None,
        "isContinuous": False, "minutesUntilNextStart": None,
        "nextScheduleName": None, "nextKind": None,
    }
    if not p["activated"]:
        return inactive
    minute %= WEEK
    enabled = [s for s in p["schedules"] if s["isEnabled"]]
    union = policy_coverage(p)
    active = [s for s in enabled if coverage(s["windows"])[minute]]
    if active:
        until = minutes_until_change(union, minute)
        return {
            "activeKinds": sorted({s["kind"] for s in active}, key=KINDS.index),
            "activeScheduleNames": [s["name"] for s in active],
            "minutesUntilRelease": until,
            "isContinuous": until is None,
            "minutesUntilNextStart": None,
            "nextScheduleName": None,
            "nextKind": None,
        }
    until = minutes_until_change(union, minute)
    if until is None:
        return inactive
    start = (minute + until) % WEEK
    nxt = next((s for s in enabled if coverage(s["windows"])[start]), None)
    result = dict(inactive)
    result["minutesUntilNextStart"] = until
    result["nextScheduleName"] = nxt["name"] if nxt else None
    result["nextKind"] = nxt["kind"] if nxt else None
    return result


# --------------------------------------------------------------------------
# Fixtures
# --------------------------------------------------------------------------
OFFICE = schedule("office", "Office hours", "office", [window(WEEKDAYS, hm(9), hm(17))])
SLEEP = schedule("sleep", "Sleep", "sleep", [window(ALL_DAYS, hm(23), hm(7))])
SLEEP_SPLIT = schedule("sleep", "Sleep", "sleep", [
    window(MON | TUE | WED | THU | SUN, hm(23), hm(7)),
    window(FRI | SAT, hm(0, 30), hm(9)),
])
NIGHT_SHIFT = schedule("shift", "Night shift", "office", [window(MON | TUE | WED, hm(22), hm(6))])
STUDY = schedule("study", "Study", "study", [window(TUE | THU, hm(16), hm(18, 30))])
GYM = schedule("gym", "Gym", "gym", [window(MON | WED | FRI, hm(6, 30), hm(7, 30))])
ALWAYS = schedule("always", "Always", "custom", [window(ALL_DAYS, 0, 0)])
SUNDAY_LATE = schedule("sunday", "Sunday wind-down", "custom", [window(SUN, hm(22), hm(2))])


def coverage_cases() -> list[dict]:
    cases = [
        ("weekday office hours", [window(WEEKDAYS, hm(9), hm(17))]),
        ("sleep crossing midnight every day", [window(ALL_DAYS, hm(23), hm(7))]),
        ("sunday night wraps into monday", [window(SUN, hm(22), hm(2))]),
        ("full day on saturday", [window(SAT, hm(8), hm(8))]),
        ("always on", [window(ALL_DAYS, 0, 0)]),
        ("overlapping windows count once", [
            window(MON, hm(9), hm(12)),
            window(MON, hm(11), hm(14)),
        ]),
        ("adjacent windows join", [
            window(TUE, hm(9), hm(12)),
            window(TUE, hm(12), hm(15)),
        ]),
        ("minimum length window", [window(WED, hm(10), hm(10, 15))]),
        ("weekend overnight", [window(WEEKEND, hm(1), hm(9, 30))]),
        ("one minute before midnight to one minute after", [window(THU, hm(23, 59), hm(0, 14))]),
    ]
    out = []
    for name, windows in cases:
        bits = coverage(windows)
        probes = sorted({0, 1, hm(9), hm(9) - 1, hm(17), hm(17) - 1, hm(23), hm(23) + DAY,
                         WEEK - 1, WEEK - 60, 6 * DAY + hm(22), DAY + hm(12), 2 * DAY + hm(10, 14),
                         2 * DAY + hm(10, 15), 3 * DAY + hm(23, 59), 4 * DAY + 13, 4 * DAY + 14,
                         5 * DAY + hm(8), 5 * DAY + hm(8) - 1, 6 * DAY + hm(8) - 1, 6 * DAY + hm(8)})
        out.append({
            "name": name,
            "windows": windows,
            "totalMinutes": sum(bits),
            "minutesPerWeekday": [sum(bits[d * DAY:(d + 1) * DAY]) for d in range(7)],
            "probes": [{"minuteOfWeek": m, "covered": bits[m]} for m in probes],
        })
    return out


def evaluation_cases() -> list[dict]:
    base = policy([OFFICE, SLEEP])
    scenarios = [
        ("monday morning before work, still asleep window", base, 0 * DAY + hm(6, 30)),
        ("monday between sleep and office", base, 0 * DAY + hm(8)),
        ("monday office start boundary", base, 0 * DAY + hm(9)),
        ("monday minute before office start", base, 0 * DAY + hm(9) - 1),
        ("monday mid office", base, 0 * DAY + hm(13)),
        ("monday office end boundary", base, 0 * DAY + hm(17)),
        ("monday evening gap", base, 0 * DAY + hm(20)),
        ("monday sleep start", base, 0 * DAY + hm(23)),
        ("saturday afternoon, no office on weekends", base, 5 * DAY + hm(13)),
        ("sunday night sleep wraps into monday", base, 6 * DAY + hm(23, 30)),
        ("wednesday overlap of night shift and sleep", policy([NIGHT_SHIFT, SLEEP]), 2 * DAY + hm(23, 30)),
        ("thursday after last night shift ends", policy([NIGHT_SHIFT]), 3 * DAY + hm(6)),
        ("thursday mid-day, next night shift is monday", policy([NIGHT_SHIFT]), 3 * DAY + hm(12)),
        ("always on is continuous", policy([ALWAYS]), 2 * DAY + hm(3)),
        ("no schedules", policy([]), hm(10)),
        ("disabled schedule is ignored", policy([dict(OFFICE, isEnabled=False), SLEEP]), hm(13)),
        ("not activated", policy([OFFICE, SLEEP], activated=False), hm(13)),
        ("weekend split sleep, saturday 00:15 gap", policy([SLEEP_SPLIT]), 5 * DAY + hm(0, 15)),
        ("weekend split sleep, saturday 00:45", policy([SLEEP_SPLIT]), 5 * DAY + hm(0, 45)),
        ("study and office overlap on tuesday", policy([OFFICE, STUDY]), 1 * DAY + hm(16, 30)),
        ("study outlasts office on tuesday", policy([OFFICE, STUDY]), 1 * DAY + hm(17, 30)),
        ("gym then sleep adjacency on monday", policy([GYM, SLEEP]), 0 * DAY + hm(6, 45)),
        ("sunday wind-down before start", policy([SUNDAY_LATE]), 6 * DAY + hm(21, 59)),
        ("sunday wind-down after midnight (monday 01:00)", policy([SUNDAY_LATE]), hm(1)),
        ("negative minute normalises", base, -60),
    ]
    out = []
    for name, p, minute in scenarios:
        out.append({"name": name, "policy": p, "minuteOfWeek": minute, "expect": evaluate(p, minute)})
    return out


def strict_cases() -> list[dict]:
    base = policy([OFFICE, SLEEP])
    shorter_office = schedule("office", "Office hours", "office", [window(WEEKDAYS, hm(10), hm(17))])
    longer_office = schedule("office", "Office hours", "office", [window(WEEKDAYS, hm(8), hm(18))])
    shifted_office = schedule("office", "Office hours", "office", [window(WEEKDAYS, hm(10), hm(18))])
    fewer_days = schedule("office", "Office hours", "office", [window(MON | TUE | WED | THU, hm(9), hm(17))])
    paused_office = dict(OFFICE, isEnabled=False)
    covered_by_sleep = schedule("extra", "Late", "custom", [window(ALL_DAYS, hm(23, 30), hm(1))])
    scenarios: list[tuple[str, dict, dict, bool]] = [
        ("add a new schedule", base, {"kind": "upsertSchedule", "schedule": STUDY}, False),
        ("extend office hours", base, {"kind": "upsertSchedule", "schedule": longer_office}, False),
        ("shorten office hours", base, {"kind": "upsertSchedule", "schedule": shorter_office}, False),
        ("shift office hours later", base, {"kind": "upsertSchedule", "schedule": shifted_office}, False),
        ("drop friday from office", base, {"kind": "upsertSchedule", "schedule": fewer_days}, False),
        ("pause office schedule", base, {"kind": "upsertSchedule", "schedule": paused_office}, False),
        ("rename only", base, {"kind": "upsertSchedule", "schedule": dict(OFFICE, name="  Work  ")}, False),
        ("change kind only", base, {"kind": "upsertSchedule", "schedule": dict(OFFICE, kind="study")}, False),
        ("delete office schedule", base, {"kind": "deleteSchedule", "scheduleId": "office"}, False),
        ("delete a schedule fully covered by another", policy([SLEEP, covered_by_sleep]),
         {"kind": "deleteSchedule", "scheduleId": "extra"}, False),
        ("delete unknown schedule", base, {"kind": "deleteSchedule", "scheduleId": "nope"}, False),
        ("turn strict mode off", base, {"kind": "setStrictMode", "boolValue": False}, False),
        ("turn strict mode on", policy([OFFICE], strict=False), {"kind": "setStrictMode", "boolValue": True}, False),
        ("shorten cooldown", base, {"kind": "setCooldownMinutes", "intValue": 240}, False),
        ("lengthen cooldown", base, {"kind": "setCooldownMinutes", "intValue": 2880}, False),
        ("cooldown below minimum", base, {"kind": "setCooldownMinutes", "intValue": 30}, False),
        ("cooldown above maximum", base, {"kind": "setCooldownMinutes", "intValue": 20000}, False),
        ("enable removal guard", base, {"kind": "setDenyAppRemoval", "boolValue": True}, False),
        ("disable removal guard", policy([OFFICE], deny=True), {"kind": "setDenyAppRemoval", "boolValue": False}, False),
        ("selection with removals", base, {"kind": "replaceSelection"}, True),
        ("selection with additions only", base, {"kind": "replaceSelection"}, False),
        ("remove pin with strict mode", base, {"kind": "removeAccountabilityPin", "boolValue": False}, False),
        ("forgotten pin recovery waits at least 72 hours", base,
         {"kind": "removeAccountabilityPin", "boolValue": True}, False),
        ("forgotten pin recovery honours a longer cooldown", policy([OFFICE], cooldown=7 * 1440),
         {"kind": "removeAccountabilityPin", "boolValue": True}, False),
        ("forgotten pin recovery is delayed even without strict mode", policy([OFFICE], strict=False),
         {"kind": "removeAccountabilityPin", "boolValue": True}, False),
        ("shorten office without strict mode", policy([OFFICE, SLEEP], strict=False),
         {"kind": "upsertSchedule", "schedule": shorter_office}, False),
        ("shorten office before activation", policy([OFFICE, SLEEP], activated=False),
         {"kind": "upsertSchedule", "schedule": shorter_office}, False),
        ("turn strict mode off before activation", policy([OFFICE], activated=False),
         {"kind": "setStrictMode", "boolValue": False}, False),
        ("shorten with a custom cooldown", policy([OFFICE], cooldown=240),
         {"kind": "upsertSchedule", "schedule": shorter_office}, False),
        ("upsert with too short a window", base,
         {"kind": "upsertSchedule", "schedule": schedule("x", "X", "custom", [window(MON, hm(9), hm(9, 10))])}, False),
        ("upsert with no weekdays", base,
         {"kind": "upsertSchedule", "schedule": schedule("x", "X", "custom", [window(0, hm(9), hm(10))])}, False),
        ("upsert with empty name", base,
         {"kind": "upsertSchedule", "schedule": schedule("x", "   ", "custom", [window(MON, hm(9), hm(10))])}, False),
        ("upsert missing payload", base, {"kind": "upsertSchedule"}, False),
    ]
    out = []
    for name, p, op, selection_reduces in scenarios:
        try:
            expect: dict[str, Any] = dict(assess(op, p, selection_reduces), error=None)
        except Invalid as error:
            expect = {"error": error.code, "reasons": [], "removedMinutesPerWeek": 0, "delaySeconds": 0}
        out.append({"name": name, "policy": p, "operation": op,
                    "selectionReduces": selection_reduces, "expect": expect})
    return out


def validation_cases() -> list[dict]:
    def many_windows(count: int) -> list[dict]:
        return [window(MON, hm(i), hm(i, 30)) for i in range(count)]

    def distinct_schedules(count: int) -> list[dict]:
        # Each schedule contributes two distinct start/end pairs.
        return [
            schedule(f"s{i}", f"S{i}", "custom", [
                window(MON, hm(i), hm(i, 20)),
                window(TUE, hm(i, 30), hm(i, 50)),
            ])
            for i in range(count)
        ]

    scenarios: list[tuple[str, dict]] = [
        ("valid policy", policy([OFFICE, SLEEP, STUDY, GYM])),
        ("empty policy is valid", policy([])),
        ("empty identifier", policy([dict(OFFICE, id="")])),
        ("identifier too long", policy([dict(OFFICE, id="x" * 65)])),
        ("blank name", policy([dict(OFFICE, name=" \t ")])),
        ("name too long", policy([dict(OFFICE, name="n" * 41)])),
        ("name at the limit", policy([dict(OFFICE, name="n" * 40)])),
        ("no windows", policy([dict(OFFICE, windows=[])])),
        ("too many windows", policy([dict(OFFICE, windows=many_windows(9))])),
        ("eight windows allowed", policy([dict(OFFICE, windows=many_windows(8))])),
        ("no weekdays", policy([dict(OFFICE, windows=[window(0, hm(9), hm(17))])])),
        ("weekday mask out of range", policy([dict(OFFICE, windows=[window(128, hm(9), hm(17))])])),
        ("negative weekday mask", policy([dict(OFFICE, windows=[window(-1, hm(9), hm(17))])])),
        ("start minute out of range", policy([dict(OFFICE, windows=[window(MON, 1440, hm(17))])])),
        ("negative end minute", policy([dict(OFFICE, windows=[window(MON, hm(9), -5)])])),
        ("fourteen minute window", policy([dict(OFFICE, windows=[window(MON, hm(9), hm(9, 14))])])),
        ("fifteen minute window", policy([dict(OFFICE, windows=[window(MON, hm(9), hm(9, 15))])])),
        ("fourteen minutes across midnight", policy([dict(OFFICE, windows=[window(MON, hm(23, 50), hm(0, 4))])])),
        ("duplicate identifiers", policy([OFFICE, dict(SLEEP, id="office")])),
        ("seventeen schedules", policy([schedule(f"s{i}", f"S{i}", "custom", [window(MON, hm(9), hm(10))])
                                        for i in range(17)])),
        ("sixteen schedules sharing one time pair", policy([
            schedule(f"s{i}", f"S{i}", "custom", [window(1 << (i % 7), hm(9), hm(10))]) for i in range(16)])),
        ("twenty distinct activities allowed", policy(distinct_schedules(10))),
        ("twenty-two distinct activities rejected", policy(distinct_schedules(11))),
        ("disabled schedules do not count towards activities",
         policy([dict(s, isEnabled=False) for s in distinct_schedules(11)])),
        ("cooldown too small", policy([OFFICE], cooldown=59)),
        ("cooldown at minimum", policy([OFFICE], cooldown=60)),
        ("cooldown at maximum", policy([OFFICE], cooldown=10080)),
        ("cooldown too large", policy([OFFICE], cooldown=10081)),
    ]
    out = []
    for name, p in scenarios:
        try:
            validate_policy(p)
            code = None
        except Invalid as error:
            code = error.code
        out.append({"name": name, "policy": p, "expectErrorCode": code})
    return out


def planner_cases() -> list[dict]:
    scenarios = [
        ("office and sleep", policy([OFFICE, SLEEP])),
        ("same times on different days collapse", policy([
            schedule("a", "A", "office", [window(MON, hm(9), hm(17))]),
            schedule("b", "B", "study", [window(SAT, hm(9), hm(17))]),
        ])),
        ("full day window is registered one minute short", policy([
            schedule("a", "A", "custom", [window(SAT, hm(8), hm(8))]),
        ])),
        ("always on from midnight", policy([ALWAYS])),
        ("split sleep", policy([SLEEP_SPLIT])),
        ("disabled schedules are not registered", policy([dict(OFFICE, isEnabled=False), SLEEP])),
        ("nothing to register", policy([])),
        ("sorted by start then end", policy([STUDY, GYM, OFFICE, SLEEP])),
    ]
    return [{"name": name, "policy": p, "activityNames": plan(p)} for name, p in scenarios]


def main() -> None:
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "test_vectors"))
    os.makedirs(root, exist_ok=True)
    files = {
        "coverage_cases.json": coverage_cases(),
        "evaluation_cases.json": evaluation_cases(),
        "strict_cases.json": strict_cases(),
        "validation_cases.json": validation_cases(),
        "planner_cases.json": planner_cases(),
    }
    for name, cases in files.items():
        path = os.path.join(root, name)
        with open(path, "w", encoding="utf-8", newline="\n") as handle:
            json.dump({"cases": cases}, handle, indent=1, sort_keys=True)
            handle.write("\n")
        print(f"wrote {len(cases):3d} cases -> test_vectors/{name}")


if __name__ == "__main__":
    main()
