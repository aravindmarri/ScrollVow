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
from datetime import date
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
MAX_LISTS = 8
MAX_LIST_NAME = 30
KINDS = ["office", "sleep", "study", "gym", "custom"]
MAX_VOWS = 12
MAX_MOTIVATION = 280
MAX_VOW_DAYS = 365
# A vow may be made to start at most this many days ahead.
MAX_VOW_LEAD_DAYS = 365
# Every day number in a vow lies in 0...LAST_DAY_NUMBER (1 January 2243).
LAST_DAY_NUMBER = 100_000
# No search looks further ahead than this many days. A vow made through the
# operations always ends within it: it starts at most a year ahead and lasts
# at most a year, and the searches look a week past the end.
HORIZON_DAYS = MAX_VOW_LEAD_DAYS + MAX_VOW_DAYS + 7
# Daily usage budgets: at most one per blocked list, in whole minutes.
MIN_BUDGET_MINUTES = 5
MAX_BUDGET_MINUTES = 720
# Every budget is watched by one daily DeviceActivity activity, whose events
# are the budgets. It counts towards the limit of twenty activities.
BUDGET_ACTIVITY = "sv.b.daily"
# Ordered from the gentlest to the strictest.
MODES = ["mindful", "focus", "vow"]


def epoch_day(year: int, month: int, day_of_month: int) -> int:
    """A calendar day as a number: days since 1 January 1970."""
    return (date(year, month, day_of_month) - date(1970, 1, 1)).days


def weekday_of(day_number: int) -> int:
    """Monday-based weekday (0...6) of a day number. 1 January 1970 was a Thursday."""
    return (day_number + 3) % 7


# The day the vectors call "today" unless they say otherwise: a Monday.
MONDAY = epoch_day(2026, 3, 2)
assert weekday_of(MONDAY) == 0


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


def schedule(sid: str, name: str, kind: str, windows: list[dict], enabled: bool = True,
             slot: int | None = None, vow_id: str | None = None) -> dict:
    s = {"id": sid, "name": name, "kind": kind, "isEnabled": enabled, "windows": windows}
    if slot is not None:
        s["selectionSlot"] = slot
    if vow_id is not None:
        s["vowId"] = vow_id
    return s


def vow(vid: str, name: str, *, mode: str = "vow", start: int = MONDAY, last: int | None = None,
        cooldown: int = 1440, committed: int | None = MONDAY, ended: int | None = None,
        motivation: str = "", archived: list[dict] | None = None) -> dict:
    """A commitment. `committed` is the day it was made; None is a draft."""
    return {"id": vid, "name": name, "motivation": motivation, "mode": mode, "startDay": start,
            "lastDay": last, "cooldownMinutes": cooldown, "committedOn": committed,
            "endedEarlyOn": ended, "archivedSchedules": archived or []}


def counts(applications: int = 0, categories: int = 0, web_domains: int = 0) -> dict[str, int]:
    return {"applications": applications, "categories": categories, "webDomains": web_domains}


def blocked_list(slot: int, name: str, items: dict[str, int] | None = None) -> dict:
    """A named blocked list. Slot 0, the main list, always exists and is not listed."""
    return {"slot": slot, "name": name, "counts": items if items is not None else counts(2)}


def policy(schedules: list[dict], *, activated: bool = True, strict: bool = True,
           cooldown: int = 1440, deny: bool = False, lists: list[dict] | None = None,
           main: dict[str, int] | None = None, vows: list[dict] | None = None,
           budgets: list[dict] | None = None) -> dict:
    p = {
        "activated": activated,
        "strictMode": strict,
        "cooldownMinutes": cooldown,
        "denyAppRemoval": deny,
        "schedules": schedules,
        "selectionLists": lists or [],
        "selectionCounts": main if main is not None else counts(3, 1),
    }
    # Written only when there are any, so that a policy without vows looks
    # exactly as it did before vows existed.
    if vows:
        p["vows"] = vows
    if budgets:
        p["budgets"] = budgets
    return p


def budget(slot: int, minutes: int) -> dict:
    """A daily usage budget for the blocked list in `slot`."""
    return {"slot": slot, "minutesPerDay": minutes}


def budgets_of(p: dict) -> list[dict]:
    return p.get("budgets", [])


def budget_for(p: dict, slot: int) -> dict | None:
    return next((b for b in budgets_of(p) if b["slot"] == slot), None)


def slot_of(s: dict) -> int:
    """The blocked list a schedule shields. No value, or 0, means the main list."""
    return s.get("selectionSlot") or 0


# --------------------------------------------------------------------------
# Vows: commitments with a period, a mode and a cooldown of their own
# --------------------------------------------------------------------------
def vows_of(p: dict) -> list[dict]:
    return p.get("vows", [])


def vow_by_id(p: dict, vid: str) -> dict | None:
    return next((v for v in vows_of(p) if v["id"] == vid), None)


def owner_of(s: dict) -> str:
    """Whose rules a schedule follows: its vow, or "" for the policy's own."""
    return s.get("vowId") or ""


def live(p: dict, s: dict) -> bool:
    """Switched on and not part of a draft. Needs no date.

    A schedule of a vow that has not been made yet is planned for nothing and
    counts for nothing. A schedule of a vow that has ended still counts until
    the vow is settled, which errs towards keeping protection.
    """
    if not s["isEnabled"]:
        return False
    vid = s.get("vowId")
    if not vid:
        return True
    v = vow_by_id(p, vid)
    return v is not None and v["committedOn"] is not None


def vow_in_force(v: dict, day_number: int) -> bool:
    """Whether windows that start on this day belong to the vow's period."""
    if v["committedOn"] is None or day_number < v["startDay"]:
        return False
    if v["lastDay"] is not None and day_number > v["lastDay"]:
        return False
    if v["endedEarlyOn"] is not None and day_number >= v["endedEarlyOn"]:
        return False
    return True


def in_force(p: dict, s: dict, day_number: int) -> bool:
    """Whether a window of `s` that starts on this day is enforced."""
    if not p["activated"] or not s["isEnabled"]:
        return False
    vid = s.get("vowId")
    if not vid:
        return True
    v = vow_by_id(p, vid)
    return v is not None and vow_in_force(v, day_number)


def covers(p: dict, s: dict, day_number: int, minute: int) -> bool:
    """Whether `s` shields at a minute of a calendar day.

    A window belongs to the day it starts on, so a window that started the
    evening before can still cover the early hours. For a schedule outside
    any vow this is exactly the weekly coverage.
    """
    for w in s["windows"]:
        span = duration(w)
        today_ok = in_force(p, s, day_number) and w["weekdayMask"] & (1 << weekday_of(day_number))
        if today_ok and w["startMinute"] <= minute < w["startMinute"] + span:
            return True
        prev = day_number - 1
        prev_ok = in_force(p, s, prev) and w["weekdayMask"] & (1 << weekday_of(prev))
        if prev_ok and w["startMinute"] <= minute + DAY < w["startMinute"] + span:
            return True
    return False


def max_bounded_day(p: dict) -> int | None:
    """The last day on which something in the policy stops being periodic."""
    days = [v["lastDay"] if v["lastDay"] is not None else v["startDay"]
            for v in vows_of(p) if v["committedOn"] is not None]
    return max(days) if days else None


def instance_bits(p: dict, schedules: list[dict], first_day: int, last_day: int, lo: int, hi: int) -> list[bool]:
    """Minutes in [lo, hi) covered by windows of `schedules` that start on
    days first_day...last_day. Minutes are counted from 1 January 1970."""
    bits = [False] * (hi - lo)
    for s in schedules:
        for d in range(first_day, last_day + 1):
            if not in_force(p, s, d):
                continue
            weekday = weekday_of(d)
            for w in s["windows"]:
                if not w["weekdayMask"] & (1 << weekday):
                    continue
                a = max(d * DAY + w["startMinute"], lo)
                b = min(d * DAY + w["startMinute"] + duration(w), hi)
                if a < b:
                    bits[a - lo:b - lo] = [True] * (b - a)
    return bits


def vow_finished(v: dict, today: int) -> bool:
    """Ended early, or past its last day."""
    return v["endedEarlyOn"] is not None or (v["lastDay"] is not None and v["lastDay"] < today)


def regime_cooldown(p: dict, owner: str) -> int:
    """Minutes a change must wait if it weakens what `owner` protects."""
    if owner == "":
        return p["cooldownMinutes"] if p["strictMode"] else 0
    v = vow_by_id(p, owner)
    if v is None or v["committedOn"] is None or v["mode"] == "mindful":
        return 0
    return v["cooldownMinutes"]


def live_vows(p: dict, today: int) -> list[dict]:
    return [v for v in vows_of(p) if v["committedOn"] is not None and not vow_finished(v, today)]


def global_weakening(p: dict, today: int) -> list[int]:
    """Cooldowns that a change to something every vow relies on must honour:
    the removal guard and the accountability PIN."""
    return [regime_cooldown(p, "")] + [regime_cooldown(p, v["id"]) for v in live_vows(p, today)]


def in_force_range(v: dict, today: int) -> tuple[int, int | None]:
    """The vow's days from today on, as (first, last); last None is open-ended."""
    first = max(v["startDay"], today)
    last = v["lastDay"]
    if v["endedEarlyOn"] is not None:
        last = v["endedEarlyOn"] - 1 if last is None else min(last, v["endedEarlyOn"] - 1)
    return first, last


def period_shortened(before: dict, after: dict, today: int) -> bool:
    """Whether a day the vow covered, today or later, is no longer covered."""
    b_first, b_last = in_force_range(before, today)
    if b_last is not None and b_last < b_first:
        return False
    a_first, a_last = in_force_range(after, today)
    if a_first > b_first:
        return True
    return a_last is not None and (b_last is None or a_last < b_last)


def removed_by_owner(before: dict, after: dict, supersets: list[list[int]],
                     today: int) -> tuple[dict[str, int], int]:
    """Protection that `before` gives and `after` does not, by owner.

    Protection is a set of (minute, list) pairs on the calendar from the
    start of today until a week after the last vow ends. A pair an owner
    protected stays protected if `after` covers that minute with the same
    list, or a list known to contain it, through the same owner or one whose
    changes wait at least as long. Otherwise moving a schedule from a strict
    vow into a gentle one would keep every minute and still let the next
    change through at once. Returns the removed pairs for each owner and the
    number of minutes, on any list, removed in the coming seven days.
    """
    bounded = [d for d in (max_bounded_day(before), max_bounded_day(after)) if d is not None]
    last = min(max([today] + bounded) + 7, today + HORIZON_DAYS)
    lo, hi = today * DAY, (last + 1) * DAY
    after_bits = {
        (b, o): instance_bits(after, [s for s in after["schedules"] if slot_of(s) == b and owner_of(s) == o],
                              today - 1, last, lo, hi)
        for b, o in sorted({(slot_of(s), owner_of(s)) for s in after["schedules"]})
    }
    owners: dict[str, int] = {}
    week = [False] * (7 * DAY)
    for a in sorted({slot_of(s) for s in before["schedules"]}):
        for owner in sorted({owner_of(s) for s in before["schedules"] if slot_of(s) == a}):
            strictness = regime_cooldown(before, owner)
            still = [False] * (hi - lo)
            for (b, other), bits in after_bits.items():
                if (b == a or [a, b] in supersets) and (other == owner or regime_cooldown(after, other) >= strictness):
                    still = [x or y for x, y in zip(still, bits)]
            mine = [s for s in before["schedules"] if slot_of(s) == a and owner_of(s) == owner]
            was = instance_bits(before, mine, today - 1, last, lo, hi)
            count = 0
            for index, (w, st) in enumerate(zip(was, still)):
                if w and not st:
                    count += 1
                    if index < 7 * DAY:
                        week[index] = True
            if count:
                owners[owner] = owners.get(owner, 0) + count
    return owners, sum(week)


def last_in_force_day(v: dict) -> int | None:
    days = []
    if v["lastDay"] is not None:
        days.append(v["lastDay"])
    if v["endedEarlyOn"] is not None:
        days.append(v["endedEarlyOn"] - 1)
    return min(days) if days else None


def settle(p: dict, today: int) -> dict | None:
    """Files away the schedules of vows that can no longer shield anything.

    A window belongs to the day it starts and lasts at most a day, so two
    days after a vow's last day nothing of it can still be running. Until
    then its schedules stay where the evaluator sees them. Returns None when
    there is nothing to settle.
    """
    nxt = json.loads(json.dumps(p))
    changed = False
    for v in vows_of(nxt):
        if v["committedOn"] is None:
            continue
        last = last_in_force_day(v)
        if last is None or today < last + 2:
            continue
        moved = [s for s in nxt["schedules"] if s.get("vowId") == v["id"]]
        if not moved:
            continue
        v["archivedSchedules"] = v["archivedSchedules"] + moved
        nxt["schedules"] = [s for s in nxt["schedules"] if s.get("vowId") != v["id"]]
        changed = True
    return nxt if changed else None


def vow_state(p: dict, v: dict, pending: list[dict], today: int) -> str:
    """The state of a vow. `pending` are the waiting changes, each with a
    targetKey and the kind of its operation."""
    if v["committedOn"] is None:
        return "draft"
    if v["endedEarlyOn"] is not None:
        return "interrupted"
    if v["lastDay"] is not None and today > v["lastDay"]:
        return "completed"
    key = "vow:" + v["id"]
    if any(change["targetKey"] == key and change["kind"] == "endVow" for change in pending):
        return "recoveryPending"
    mine = {"schedule:" + s["id"] for s in p["schedules"] if s.get("vowId") == v["id"]}
    if any(change["targetKey"] == key or change["targetKey"] in mine for change in pending):
        return "changePending"
    if today < v["startDay"]:
        return "scheduled"
    return "active"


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
    windows = [w for s in p["schedules"] if live(p, s) for w in s["windows"]]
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
    """The DeviceActivity activities a policy needs: one per distinct start
    and end of a live schedule window, sorted, then the budget activity."""
    pairs = sorted({monitored(w) for s in p["schedules"] if live(p, s) for w in s["windows"]})
    names = [f"sv.w.{start:04d}.{end:04d}" for start, end in pairs]
    if budgets_of(p):
        names.append(BUDGET_ACTIVITY)
    return names


def validate_budgets(p: dict, known: set[int]) -> None:
    for b in budgets_of(p):
        if b["slot"] not in known:
            raise Invalid("unknown_selection_list")
        if not MIN_BUDGET_MINUTES <= b["minutesPerDay"] <= MAX_BUDGET_MINUTES:
            raise Invalid("invalid_budget")
    if len({b["slot"] for b in budgets_of(p)}) != len(budgets_of(p)):
        raise Invalid("duplicate_budget")


def validate_lists(lists: list[dict]) -> None:
    if len(lists) > MAX_LISTS:
        raise Invalid("too_many_lists")
    for entry in lists:
        if not 1 <= entry["slot"] <= MAX_LISTS:
            raise Invalid("invalid_list_slot")
        name = entry["name"].strip()
        if not name:
            raise Invalid("empty_list_name")
        if len(name) > MAX_LIST_NAME:
            raise Invalid("list_name_too_long")
    if len({entry["slot"] for entry in lists}) != len(lists):
        raise Invalid("duplicate_list_slot")
    if len({entry["name"].strip().lower() for entry in lists}) != len(lists):
        raise Invalid("duplicate_list_name")


def validate_vows(vows: list[dict]) -> None:
    if len(vows) > MAX_VOWS:
        raise Invalid("too_many_vows")
    for v in vows:
        if not v["id"] or len(v["id"]) > 64:
            raise Invalid("invalid_vow_identifier")
        name = v["name"].strip()
        if not name:
            raise Invalid("empty_vow_name")
        if len(name) > MAX_NAME:
            raise Invalid("vow_name_too_long")
        if len(v["motivation"].strip()) > MAX_MOTIVATION:
            raise Invalid("motivation_too_long")
        if v["mode"] not in MODES:
            raise Invalid("invalid_vow_mode")
        cooldown = v["cooldownMinutes"]
        in_range = MIN_COOLDOWN <= cooldown <= MAX_COOLDOWN
        # Mindful asks for no delay; Vow insists on one; Focus may have one.
        allowed = {"mindful": cooldown == 0, "focus": cooldown == 0 or in_range, "vow": in_range}[v["mode"]]
        if not allowed:
            raise Invalid("invalid_vow_cooldown")
        days = [v["startDay"], v["lastDay"], v["committedOn"], v["endedEarlyOn"]]
        if any(d is not None and not 0 <= d <= LAST_DAY_NUMBER for d in days):
            raise Invalid("invalid_vow_period")
        if v["lastDay"] is not None:
            if v["lastDay"] < v["startDay"]:
                raise Invalid("invalid_vow_period")
            if v["lastDay"] - v["startDay"] + 1 > MAX_VOW_DAYS:
                raise Invalid("vow_too_long")
    if len({v["id"] for v in vows}) != len(vows):
        raise Invalid("duplicate_vow_id")


def validate_policy(p: dict) -> None:
    if len(p["schedules"]) > MAX_SCHEDULES:
        raise Invalid("too_many_schedules")
    if len({s["id"] for s in p["schedules"]}) != len(p["schedules"]):
        raise Invalid("duplicate_schedule_id")
    validate_lists(p["selectionLists"])
    validate_vows(vows_of(p))
    known = {0} | {entry["slot"] for entry in p["selectionLists"]}
    for s in p["schedules"]:
        validate_schedule(s)
        if slot_of(s) not in known:
            raise Invalid("unknown_selection_list")
        if s.get("vowId") and vow_by_id(p, s["vowId"]) is None:
            raise Invalid("unknown_vow")
    validate_budgets(p, known)
    if not MIN_COOLDOWN <= p["cooldownMinutes"] <= MAX_COOLDOWN:
        raise Invalid("cooldown_out_of_range")
    if len(plan(p)) > MAX_ACTIVITIES:
        raise Invalid("too_many_activities")


def find_vow(p: dict, op: dict) -> dict:
    vid = op.get("vowId")
    if vid is None:
        raise Invalid("missing_payload")
    v = vow_by_id(p, vid)
    if v is None:
        raise Invalid("vow_not_found")
    return v


def applying(op: dict, p: dict, today: int = MONDAY) -> dict:
    nxt = json.loads(json.dumps(p))
    kind = op["kind"]
    if kind == "upsertSchedule":
        s = op.get("schedule")
        if s is None:
            raise Invalid("missing_payload")
        s = dict(s)
        s["name"] = s["name"].strip()
        if not s.get("selectionSlot"):
            # The main list is written as "no slot".
            s.pop("selectionSlot", None)
        if not s.get("vowId"):
            s.pop("vowId", None)
        validate_schedule(s)
        owner = vow_by_id(nxt, s["vowId"]) if s.get("vowId") else None
        if owner is not None and vow_finished(owner, today):
            raise Invalid("vow_finished")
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
    elif kind == "upsertSelectionList":
        name = op.get("stringValue")
        if name is None:
            raise Invalid("missing_payload")
        name = name.strip()
        slot = op.get("intValue")
        if slot is None:
            # A new list takes the lowest free slot.
            used = {entry["slot"] for entry in nxt["selectionLists"]}
            free = [candidate for candidate in range(1, MAX_LISTS + 1) if candidate not in used]
            if not free:
                raise Invalid("too_many_lists")
            nxt["selectionLists"].append({"slot": free[0], "name": name, "counts": counts()})
        else:
            for entry in nxt["selectionLists"]:
                if entry["slot"] == slot:
                    entry["name"] = name
                    break
            else:
                raise Invalid("unknown_selection_list")
    elif kind == "deleteSelectionList":
        slot = op.get("intValue")
        if slot is None:
            raise Invalid("missing_payload")
        if not any(entry["slot"] == slot for entry in nxt["selectionLists"]):
            raise Invalid("unknown_selection_list")
        if any(slot_of(s) == slot for s in nxt["schedules"]) or budget_for(nxt, slot) is not None:
            raise Invalid("list_in_use")
        nxt["selectionLists"] = [entry for entry in nxt["selectionLists"] if entry["slot"] != slot]
    elif kind == "replaceSelection":
        slot = op.get("intValue") or 0
        if slot != 0 and not any(entry["slot"] == slot for entry in nxt["selectionLists"]):
            raise Invalid("unknown_selection_list")
    elif kind == "removeAccountabilityPin":
        pass
    elif kind == "upsertBudget":
        b = op.get("budget")
        if b is None:
            raise Invalid("missing_payload")
        existing = budget_for(nxt, b["slot"])
        if existing is None:
            nxt.setdefault("budgets", []).append(dict(b))
        else:
            existing["minutesPerDay"] = b["minutesPerDay"]
    elif kind == "deleteBudget":
        slot = op.get("intValue")
        if slot is None:
            raise Invalid("missing_payload")
        if budget_for(nxt, slot) is None:
            raise Invalid("budget_not_found")
        nxt["budgets"] = [b for b in budgets_of(nxt) if b["slot"] != slot]
        if not nxt["budgets"]:
            del nxt["budgets"]
    elif kind == "upsertVow":
        v = op.get("vow")
        if v is None:
            raise Invalid("missing_payload")
        v = json.loads(json.dumps(v))
        v["name"] = v["name"].strip()
        v["motivation"] = v["motivation"].strip()
        existing = vow_by_id(nxt, v["id"])
        if existing is None:
            # A new vow is a draft. Making it, ending it and settling it
            # happen through their own operations, never through an edit.
            v["committedOn"] = None
            v["endedEarlyOn"] = None
            v["archivedSchedules"] = []
            nxt.setdefault("vows", []).append(v)
        else:
            if vow_finished(existing, today):
                raise Invalid("vow_finished")
            if existing["committedOn"] is not None:
                if v["startDay"] != existing["startDay"] and v["startDay"] < today:
                    raise Invalid("vow_start_in_past")
                if v["startDay"] != existing["startDay"] and v["startDay"] > today + MAX_VOW_LEAD_DAYS:
                    raise Invalid("vow_start_too_far")
                if v["lastDay"] is not None and v["lastDay"] != existing["lastDay"] and v["lastDay"] < today:
                    raise Invalid("vow_end_in_past")
            for key in ("name", "motivation", "mode", "startDay", "lastDay", "cooldownMinutes"):
                existing[key] = v[key]
    elif kind == "commitVow":
        v = find_vow(nxt, op)
        if v["committedOn"] is not None:
            raise Invalid("vow_not_draft")
        if not any(s["isEnabled"] and s.get("vowId") == v["id"] for s in nxt["schedules"]):
            raise Invalid("vow_has_no_schedules")
        if v["startDay"] < today:
            raise Invalid("vow_start_in_past")
        if v["startDay"] > today + MAX_VOW_LEAD_DAYS:
            raise Invalid("vow_start_too_far")
        v["committedOn"] = today
    elif kind == "endVow":
        v = find_vow(nxt, op)
        if v["committedOn"] is None:
            raise Invalid("vow_not_committed")
        if vow_finished(v, today):
            raise Invalid("vow_finished")
        v["endedEarlyOn"] = today
    elif kind == "deleteVow":
        v = find_vow(nxt, op)
        if v["committedOn"] is not None and not vow_finished(v, today):
            raise Invalid("vow_in_force")
        nxt["vows"] = [x for x in vows_of(nxt) if x["id"] != v["id"]]
        if not nxt["vows"]:
            del nxt["vows"]
        nxt["schedules"] = [s for s in nxt["schedules"] if s.get("vowId") != v["id"]]
    else:
        raise AssertionError(kind)
    validate_policy(nxt)
    return nxt


def slot_coverage(p: dict, slot: int) -> list[bool]:
    """Minutes in which the enabled schedules shield the list in `slot`."""
    return coverage([w for s in p["schedules"] if live(p, s) and slot_of(s) == slot
                     for w in s["windows"]])


def enabled_slots(p: dict) -> list[int]:
    return sorted({slot_of(s) for s in p["schedules"] if live(p, s)})


def removed_minutes(before: dict, after: dict, supersets: list[list[int]]) -> int:
    """Minutes of the week in which something that was shielded no longer is.

    Protection is a set of (minute, list) pairs, not of minutes. A minute that
    list A covered stays protected only if, afterwards, that minute is covered
    by A itself or by a list known to contain everything in A. `supersets`
    holds those facts as [smaller, larger] pairs; the caller, who can compare
    the opaque tokens, supplies them.
    """
    removed = [False] * WEEK
    for a in enabled_slots(before):
        was = slot_coverage(before, a)
        still = [False] * WEEK
        for b in enabled_slots(after):
            if b == a or [a, b] in supersets:
                for minute, covered in enumerate(slot_coverage(after, b)):
                    if covered:
                        still[minute] = True
        for minute in range(WEEK):
            if was[minute] and not still[minute]:
                removed[minute] = True
    return sum(removed)


COVERAGE_KINDS = ("upsertSchedule", "deleteSchedule", "upsertVow", "commitVow", "endVow", "deleteVow")


def assess(op: dict, p: dict, selection_reduces: bool,
           supersets: list[list[int]] | None = None, today: int = MONDAY) -> dict[str, Any]:
    """Whether a change weakens protection, by how much, and how long it waits.

    A change waits for the longest cooldown among the owners whose protection
    it weakens: the policy's own (strict mode and its delay) for schedules
    outside any vow, and each vow's own for that vow.
    """
    nxt = applying(op, p, today)
    supersets = supersets or []
    reasons: list[str] = []
    cooldowns: list[int] = []
    removed = 0
    kind = op["kind"]
    if kind in COVERAGE_KINDS:
        if vows_of(p) or vows_of(nxt):
            owners, removed = removed_by_owner(p, nxt, supersets, today)
            if owners:
                reasons.append("coverageReduced")
                cooldowns += [regime_cooldown(p, owner) for owner in owners]
        else:
            # Without vows protection is the same every week, and this is
            # the comparison the app has always made.
            removed = removed_minutes(p, nxt, supersets)
            if removed > 0:
                reasons.append("coverageReduced")
                cooldowns.append(regime_cooldown(p, ""))
    if kind in ("upsertVow", "endVow"):
        vid = op["vow"]["id"] if kind == "upsertVow" else op["vowId"]
        before, after = vow_by_id(p, vid), vow_by_id(nxt, vid)
        if before is not None and before["committedOn"] is not None:
            structural = []
            if period_shortened(before, after, today):
                structural.append("commitmentShortened")
            if MODES.index(after["mode"]) < MODES.index(before["mode"]):
                structural.append("modeWeakened")
            if after["cooldownMinutes"] < before["cooldownMinutes"]:
                structural.append("cooldownShortened")
            if structural:
                reasons += structural
                cooldowns.append(regime_cooldown(p, vid))
    elif kind == "setStrictMode":
        if p["strictMode"] and not nxt["strictMode"]:
            reasons.append("strictModeDisabled")
            cooldowns.append(regime_cooldown(p, ""))
    elif kind == "setCooldownMinutes":
        if nxt["cooldownMinutes"] < p["cooldownMinutes"]:
            reasons.append("cooldownShortened")
            cooldowns.append(regime_cooldown(p, ""))
    elif kind == "setDenyAppRemoval":
        if p["denyAppRemoval"] and not nxt["denyAppRemoval"]:
            reasons.append("removalGuardDisabled")
            cooldowns += global_weakening(p, today)
    elif kind == "replaceSelection":
        # Taking items off a list only weakens anything if a schedule that
        # still has days to come uses it.
        slot = op.get("intValue") or 0
        users = {owner_of(s) for s in p["schedules"] if slot_of(s) == slot and live(p, s)
                 and (owner_of(s) == "" or not vow_finished(vow_by_id(p, owner_of(s)), today))}
        if budget_for(p, slot) is not None:
            # A budget limits everything on its list; taking items off the
            # list frees them from it.
            users.add("")
        if selection_reduces and users:
            reasons.append("selectionReduced")
            cooldowns += [regime_cooldown(p, owner) for owner in users]
    elif kind == "removeAccountabilityPin":
        reasons.append("accountabilityPinRemoved")
        cooldowns += global_weakening(p, today)
    elif kind == "upsertBudget":
        before = budget_for(p, op["budget"]["slot"])
        if before is not None and op["budget"]["minutesPerDay"] > before["minutesPerDay"]:
            reasons.append("budgetLoosened")
            cooldowns.append(regime_cooldown(p, ""))
    elif kind == "deleteBudget":
        reasons.append("budgetLoosened")
        cooldowns.append(regime_cooldown(p, ""))

    delay = 0
    if p["activated"]:
        if kind == "removeAccountabilityPin" and op.get("boolValue") is True:
            vow_cooldowns = [regime_cooldown(p, v["id"]) for v in live_vows(p, today)]
            delay = max([p["cooldownMinutes"], PIN_RECOVERY_MIN] + vow_cooldowns) * 60
        elif reasons:
            delay = max(cooldowns + [0]) * 60
    return {"reasons": reasons, "removedMinutesPerWeek": removed, "delaySeconds": delay}


def evaluate(p: dict, minute: int) -> dict[str, Any]:
    inactive = {
        "activeKinds": [], "activeSlots": [], "activeScheduleNames": [], "minutesUntilRelease": None,
        "isContinuous": False, "minutesUntilNextStart": None,
        "nextScheduleName": None, "nextKind": None,
    }
    if not p["activated"]:
        return inactive
    minute %= WEEK
    enabled = [s for s in p["schedules"] if live(p, s)]
    union = policy_coverage(p)
    active = [s for s in enabled if coverage(s["windows"])[minute]]
    if active:
        until = minutes_until_change(union, minute)
        return {
            "activeKinds": sorted({s["kind"] for s in active}, key=KINDS.index),
            "activeSlots": sorted({slot_of(s) for s in active}),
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


def evaluate_on(p: dict, day_number: int, minute: int) -> dict[str, Any]:
    """The same answer as `evaluate`, on a calendar day, with vows' periods.

    For a policy without vows it agrees with `evaluate` at the matching
    minute of the week. With vows it looks far enough ahead to see the last
    vow end, and a week further, so that "until" and "next" are real dates.
    """
    inactive = {
        "activeKinds": [], "activeSlots": [], "activeScheduleNames": [], "minutesUntilRelease": None,
        "isContinuous": False, "minutesUntilNextStart": None,
        "nextScheduleName": None, "nextKind": None,
    }
    if not p["activated"]:
        return inactive
    now = day_number * DAY + minute
    active = [s for s in p["schedules"] if covers(p, s, day_number, minute)]
    end = now + WEEK
    bounded = max_bounded_day(p)
    if bounded is not None:
        end = max(end, (min(bounded, day_number + HORIZON_DAYS) + 1) * DAY + WEEK)
    end = min(end, now + HORIZON_DAYS * DAY)
    lo, hi = now + 1, end + 1
    bits = instance_bits(p, p["schedules"], day_number - 1, end // DAY, lo, hi)
    if active:
        until = next((index + 1 for index, covered in enumerate(bits) if not covered), None)
        return {
            "activeKinds": sorted({s["kind"] for s in active}, key=KINDS.index),
            "activeSlots": sorted({slot_of(s) for s in active}),
            "activeScheduleNames": [s["name"] for s in active],
            "minutesUntilRelease": until,
            "isContinuous": until is None,
            "minutesUntilNextStart": None,
            "nextScheduleName": None,
            "nextKind": None,
        }
    until = next((index + 1 for index, covered in enumerate(bits) if covered), None)
    if until is None:
        return inactive
    start = now + until
    nxt = next((s for s in p["schedules"] if covers(p, s, start // DAY, start % DAY)), None)
    result = dict(inactive)
    result["minutesUntilNextStart"] = until
    result["nextScheduleName"] = nxt["name"] if nxt else None
    result["nextKind"] = nxt["kind"] if nxt else None
    return result


# --------------------------------------------------------------------------
# Policy simulator
# --------------------------------------------------------------------------
SHORT_GAP_MINUTES = 30
CAPACITY_WARNING = 16


def day(weekday: int, skipped: list[int] | None = None, repeated: list[int] | None = None,
        day_number: int | None = None) -> dict:
    """One calendar day of a simulation.

    `skipped` is a [from, to) range of wall-clock minutes that does not happen
    (clocks go forward); `repeated` is a range that happens twice (clocks go
    back). The platform works these out from the real time zone and hands them
    in, so that this code needs no time-zone database. `day_number`, when
    given, is the date, which vows need.
    """
    entry = {"weekday": weekday, "skipped": skipped, "repeated": repeated}
    if day_number is not None:
        entry["day"] = day_number
    return entry


def calendar_week(first: int, count: int = 7) -> list[dict]:
    """Consecutive calendar days from the day number `first`."""
    return [day(weekday_of(first + offset), day_number=first + offset) for offset in range(count)]


def week_from(weekday: int) -> list[dict]:
    return [day((weekday + offset) % 7) for offset in range(7)]


def list_items(p: dict, slot: int) -> int:
    if slot == 0:
        return sum(p["selectionCounts"].values())
    for entry in p["selectionLists"]:
        if entry["slot"] == slot:
            return sum(entry["counts"].values())
    return 0


def overlap(a_from: int, a_to: int, b: list[int] | None) -> int:
    if b is None:
        return 0
    return max(0, min(a_to, b[1]) - max(a_from, b[0]))


def simulate(p: dict, days: list[dict], changes: list[dict]) -> dict[str, Any]:
    """What the policy is expected to do over consecutive calendar days.

    `changes` are pending changes in time order, each with the day and minute
    from which it may apply. The result is what the rules say, minute by
    minute. It is not evidence that a device enforces any of it.
    """
    total = len(days) * DAY
    in_force = json.loads(json.dumps(p))
    notes: list[dict] = []
    markers: list[dict] = []
    ordered = sorted(changes, key=lambda c: (c["dayIndex"], c["minuteOfDay"]))

    # The active schedules for every minute, with pending changes applied from
    # the minute they may take effect. Each entry is (id, kind, slot) as the
    # schedule stood at that minute.
    active: list[tuple[tuple[str, str, int], ...]] = []
    cursor = 0
    cached: list[tuple[tuple[str, str, int], list[bool]]] = []

    def rebuild() -> None:
        cached.clear()
        for s in in_force["schedules"]:
            if live(in_force, s):
                cached.append(((s["id"], s["kind"], slot_of(s)), coverage(s["windows"])))

    rebuild()
    for index, entry in enumerate(days):
        for minute in range(DAY):
            while cursor < len(ordered) and (ordered[cursor]["dayIndex"], ordered[cursor]["minuteOfDay"]) <= (index, minute):
                change = ordered[cursor]
                cursor += 1
                operation = change.get("operation")
                alters = False
                if operation is not None:
                    try:
                        change_day = days[change["dayIndex"]].get("day")
                        in_force = applying(operation, in_force, 0 if change_day is None else change_day)
                        alters = operation["kind"] in COVERAGE_KINDS
                        rebuild()
                    except Invalid:
                        notes.append({"code": "change_dropped", "dayIndex": change["dayIndex"],
                                      "minuteOfDay": change["minuteOfDay"], "changeId": change["id"]})
                markers.append({"changeId": change["id"], "dayIndex": change["dayIndex"],
                                "minuteOfDay": change["minuteOfDay"], "altersTimeline": alters})
            if entry.get("day") is None:
                minute_of_week = entry["weekday"] * DAY + minute
                active.append(tuple(key for key, bits in cached if bits[minute_of_week]))
            else:
                # A calendar day: vows count only within their periods. The
                # simulation shows the plan as if it were in force.
                current = dict(in_force, activated=True)
                active.append(tuple((s["id"], s["kind"], slot_of(s)) for s in in_force["schedules"]
                                    if covers(current, s, entry["day"], minute)))

    # Days: runs of minutes with the same active schedules.
    out_days = []
    protected_total = 0
    length_total = 0
    for index, entry in enumerate(days):
        segments = []
        start = 0
        for minute in range(1, DAY + 1):
            here = active[index * DAY + minute] if minute < DAY else None
            before = active[index * DAY + minute - 1]
            if minute == DAY or here != before:
                if before:
                    segments.append({
                        "startMinute": start,
                        "endMinute": minute,
                        "scheduleIds": [sid for sid, _, _ in before],
                        "kinds": sorted({kind for _, kind, _ in before}, key=KINDS.index),
                        "slots": sorted({slot for _, _, slot in before}),
                    })
                start = minute
        protected = 0
        for segment in segments:
            protected += segment["endMinute"] - segment["startMinute"]
            protected -= overlap(segment["startMinute"], segment["endMinute"], entry["skipped"])
            protected += overlap(segment["startMinute"], segment["endMinute"], entry["repeated"])
        length = DAY
        if entry["skipped"]:
            length -= entry["skipped"][1] - entry["skipped"][0]
            affected = sum(overlap(s["startMinute"], s["endMinute"], entry["skipped"]) for s in segments)
            notes.append({"code": "dst_skipped", "dayIndex": index, "minuteOfDay": entry["skipped"][0],
                          "endMinute": entry["skipped"][1], "minutes": affected})
        if entry["repeated"]:
            length += entry["repeated"][1] - entry["repeated"][0]
            affected = sum(overlap(s["startMinute"], s["endMinute"], entry["repeated"]) for s in segments)
            notes.append({"code": "dst_repeated", "dayIndex": index, "minuteOfDay": entry["repeated"][0],
                          "endMinute": entry["repeated"][1], "minutes": affected})
        out_days.append({"weekday": entry["weekday"], "lengthMinutes": length,
                         "protectedMinutes": protected, "segments": segments})
        protected_total += protected
        length_total += length

    covered = [bool(a) for a in active]
    if not any(covered):
        notes.append({"code": "nothing_scheduled"})
    elif all(covered):
        notes.append({"code": "always_on"})

    # A schedule ends while another carries on.
    for g in range(1, total):
        if not active[g]:
            continue
        if active[g] == active[g - 1]:
            continue
        still = {sid for sid, _, _ in active[g]}
        ended = [entry for entry in active[g - 1] if entry[0] not in still]
        if not ended:
            continue
        until = next((h for h in range(g + 1, total) if not active[h]), None)
        for sid, _, slot in ended:
            notes.append({
                "code": "overlap_extends",
                "dayIndex": g // DAY,
                "minuteOfDay": g % DAY,
                "scheduleId": sid,
                "continuing": [other for other, _, _ in active[g]],
                "untilDayIndex": None if until is None else until // DAY,
                "untilMinute": None if until is None else until % DAY,
                "sameList": any(other_slot == slot for _, _, other_slot in active[g]),
            })

    # Short unprotected gaps between two protected stretches.
    g = 0
    while g < total:
        if covered[g]:
            g += 1
            continue
        end = g
        while end < total and not covered[end]:
            end += 1
        if g > 0 and end < total and end - g < SHORT_GAP_MINUTES:
            notes.append({"code": "short_gap", "dayIndex": g // DAY, "minuteOfDay": g % DAY,
                          "untilDayIndex": end // DAY, "untilMinute": end % DAY, "minutes": end - g})
        g = end

    # Whole-policy observations, made on the policy as it stands today.
    enabled = [s for s in p["schedules"] if live(p, s)]
    for s in enabled:
        own = coverage(s["windows"])
        # Only schedules that last at least as long can stand in for this one:
        # the policy's own, or the same vow's.
        others = coverage([w for o in enabled if o["id"] != s["id"] and slot_of(o) == slot_of(s)
                           and owner_of(o) in ("", owner_of(s)) for w in o["windows"]])
        if all(others[m] for m in range(WEEK) if own[m]):
            notes.append({"code": "redundant_schedule", "scheduleId": s["id"]})
    for s in enabled:
        if list_items(p, slot_of(s)) == 0:
            notes.append({"code": "list_empty", "scheduleId": s["id"], "slot": slot_of(s)})
    required = len(plan(p))
    if required >= CAPACITY_WARNING:
        notes.append({"code": "capacity_high", "count": required})
    # Budgets: what usage will do is unknown, so each is pointed out.
    for b in budgets_of(p):
        notes.append({"code": "budget_limit", "slot": b["slot"], "minutes": b["minutesPerDay"]})
    # Vows that begin or end on one of the days shown.
    index_of = {entry["day"]: index for index, entry in enumerate(days) if entry.get("day") is not None}
    for v in vows_of(p):
        if v["committedOn"] is None or v["endedEarlyOn"] is not None:
            continue
        if v["startDay"] in index_of:
            notes.append({"code": "vow_starts", "dayIndex": index_of[v["startDay"]], "vowId": v["id"]})
        if v["lastDay"] is not None and v["lastDay"] in index_of:
            notes.append({"code": "vow_ends", "dayIndex": index_of[v["lastDay"]], "vowId": v["id"]})

    return {
        "days": out_days,
        "totalProtectedMinutes": protected_total,
        "totalMinutes": length_total,
        "changes": markers,
        "notes": notes,
        "activitiesRequired": required,
        "activityLimit": MAX_ACTIVITIES,
    }


# --------------------------------------------------------------------------
# Protection integrity (VowGuard)
# --------------------------------------------------------------------------
def slot_fact(slot: int, *, referenced: bool = False, items: int = 0, voided: bool = False,
              shield: bool = False) -> dict:
    return {"slot": slot, "referenced": referenced, "items": items, "voided": voided,
            "shieldApplied": shield}


def facts(**overrides: Any) -> dict:
    """What the app can observe. The default is a healthy, idle, activated setup."""
    base: dict[str, Any] = {
        "appGroupAvailable": True,
        "isSimulator": False,
        "authorization": "approved",
        "policy": "loaded",
        "activated": True,
        "intendedSlots": [],
        "nextStartKnown": True,
        "slots": [slot_fact(0, referenced=True, items=4)],
        "legacyShieldApplied": False,
        "monitoringPlanned": ["sv.w.0540.1020"],
        "monitoringRegistered": ["sv.w.0540.1020"],
        "monitoringFailures": 0,
        "monitoringUpToDate": True,
        "clockSuspicious": False,
        "timeZoneGrace": False,
        "missedBoundaries": 0,
        "recentExtensionErrors": 0,
        "pendingDue": 0,
        "secondsSinceShieldSeen": None,
        "secondsSinceWindowStart": None,
    }
    base.update(overrides)
    return base


AUTHORIZATION_FINDINGS = {
    "notDetermined": ("authorization_required", "authorize"),
    "denied": ("authorization_required", "authorize"),
    "revoked": ("authorization_revoked", "authorize"),
    "restricted": ("authorization_restricted", "openSettings"),
    "unavailable": ("authorization_unavailable", "none"),
    "missingEntitlement": ("entitlement_missing", "none"),
    "unsupportedEnvironment": ("environment_unsupported", "none"),
}


def integrity(i: dict) -> dict[str, Any]:
    """Turns observable facts into a state, three levels of evidence and findings.

    The three levels are kept apart on purpose: what the plan intends, whether
    the app's own stores and registrations match it, and whether iOS has been
    seen to draw a shield. The last is the only evidence of enforcement, and
    its absence is never treated as a fault.
    """
    findings: list[dict] = []

    def add(code: str, severity: str, action: str = "none", slot: int | None = None) -> None:
        findings.append({"code": code, "severity": severity, "action": action, "slot": slot})

    any_shield = i["legacyShieldApplied"] or any(s["shieldApplied"] for s in i["slots"])
    approved = i["authorization"] == "approved"

    if not i["appGroupAvailable"]:
        add("app_group_unavailable", "critical")
    if i["isSimulator"]:
        add("environment_simulator", "critical")
    if not approved:
        code, action = AUTHORIZATION_FINDINGS[i["authorization"]]
        add(code, "critical", action)

    if i["policy"] == "corrupt":
        add("policy_corrupt", "critical", "restore")
    elif i["policy"] == "missing" and any_shield:
        add("policy_missing", "critical", "restore")
    elif i["policy"] == "recoveredFromBackup":
        add("policy_recovered_from_backup", "info")

    readable = i["policy"] in ("loaded", "recoveredFromBackup")
    # Stores and registrations are only worth judging where enforcement is possible.
    judged = (i["appGroupAvailable"] and not i["isSimulator"] and readable and i["activated"]
              and approved)

    if readable and i["activated"]:
        for s in i["slots"]:
            if not s["referenced"]:
                continue
            if s["voided"]:
                add("selection_voided", "critical", "chooseApps", s["slot"])
            elif s["items"] == 0:
                add("selection_empty", "critical", "chooseApps", s["slot"])

    if judged:
        for s in i["slots"]:
            intended = s["slot"] in i["intendedSlots"]
            if intended and not s["voided"] and s["items"] > 0 and not s["shieldApplied"]:
                add("shield_not_applied", "critical", "reconcile", s["slot"])
            elif not intended and s["shieldApplied"]:
                add("shield_unexpected", "warning", "reconcile", s["slot"])
        if i["legacyShieldApplied"]:
            add("legacy_shield", "warning", "reconcile")

        planned, registered = set(i["monitoringPlanned"]), set(i["monitoringRegistered"])
        if planned - registered:
            add("monitoring_missing", "critical", "reregister")
        elif i["monitoringFailures"] > 0:
            add("monitoring_failed", "critical", "reregister")
        elif not i["monitoringUpToDate"]:
            add("monitoring_outdated", "warning", "reregister")
        if registered - planned:
            add("monitoring_stale", "warning", "reregister")

        if i["missedBoundaries"] >= 3:
            add("monitor_not_running", "warning", "reregister")
        elif i["missedBoundaries"] > 0:
            add("monitor_late", "info")
        if i["pendingDue"] > 0:
            add("pending_not_applied", "warning", "reconcile")

    if i["clockSuspicious"]:
        add("clock_suspicious", "info")
    if i["timeZoneGrace"]:
        add("time_zone_grace", "info")
    if i["recentExtensionErrors"] > 0:
        add("extension_errors", "warning", "exportDiagnostics")

    critical = any(f["severity"] == "critical" for f in findings)
    intended_now = judged and bool(i["intendedSlots"])
    if not i["appGroupAvailable"] or i["isSimulator"] or i["authorization"] in ("missingEntitlement", "unsupportedEnvironment"):
        state = "unavailable"
    elif i["policy"] == "corrupt" or (i["policy"] == "missing" and any_shield):
        state = "recoveryRequired"
    elif not i["activated"]:
        state = "notConfigured"
    elif not approved:
        state = "awaitingAuthorization"
    elif critical:
        state = "degraded"
    elif intended_now:
        state = "active"
    elif i["nextStartKnown"]:
        state = "scheduled"
    else:
        state = "idle"

    if not judged:
        observed = "unknown"
    elif any(f["code"] in ("shield_not_applied", "shield_unexpected", "legacy_shield",
                           "monitoring_missing", "monitoring_failed") for f in findings):
        observed = "mismatch"
    else:
        observed = "match"

    seen, window = i["secondsSinceShieldSeen"], i["secondsSinceWindowStart"]
    if not intended_now:
        evidence = "notApplicable"
    elif seen is None:
        evidence = "never"
    elif window is not None and seen <= window:
        evidence = "seenThisWindow"
    else:
        evidence = "seenEarlier"

    return {"state": state, "intended": intended_now, "observed": observed, "evidence": evidence,
            "findings": findings}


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

SOCIAL = blocked_list(1, "Social")
GAMES = blocked_list(2, "Games")
OFFICE_SOCIAL = schedule("office", "Office hours", "office", [window(WEEKDAYS, hm(9), hm(17))], slot=1)
DEEP_WORK = schedule("deep", "Deep work", "study", [window(WEEKDAYS, hm(10), hm(12))], slot=1)

# Vows. MONDAY is "today" unless a case says otherwise.
EVENINGS = vow("evenings", "Reclaim my evenings", start=MONDAY, last=MONDAY + 6)
EVENING = schedule("evening", "Evening", "custom", [window(ALL_DAYS, hm(19), hm(22))], vow_id="evenings")
NIGHTS = vow("nights", "Sleep on time", start=MONDAY + 2, last=MONDAY + 4)
NIGHT = schedule("night", "Lights out", "sleep", [window(ALL_DAYS, hm(23), hm(7))], vow_id="nights")
WITH_EVENINGS = policy([OFFICE, SLEEP, EVENING], vows=[EVENINGS])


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
        ("a schedule on its own list", policy([OFFICE_SOCIAL, SLEEP], lists=[SOCIAL]), hm(13)),
        ("two lists shielded at once", policy([OFFICE_SOCIAL, STUDY], lists=[SOCIAL]), 1 * DAY + hm(16, 30)),
        ("two schedules sharing one custom list", policy([OFFICE_SOCIAL, DEEP_WORK], lists=[SOCIAL]),
         2 * DAY + hm(11)),
        ("slot zero written out is the main list", policy([dict(OFFICE, selectionSlot=0)]), hm(13)),
    ]
    out = []
    for name, p, minute in scenarios:
        expect = evaluate(p, minute)
        # The calendar evaluation must give the same answer for a policy
        # without vows, on any day with the same weekday.
        weekday, minute_of_day = divmod(minute % WEEK, DAY)
        assert evaluate_on(p, MONDAY + weekday, minute_of_day) == expect, name
        assert evaluate_on(p, MONDAY + 70 + weekday, minute_of_day) == expect, name
        out.append({"name": name, "policy": p, "minuteOfWeek": minute, "expect": expect})

    always_vow = vow("always", "Three days", start=MONDAY, last=MONDAY + 2)
    ongoing = vow("ongoing", "For good", start=MONDAY - 7, last=None)
    later_evenings = vow("later", "Second week", start=MONDAY, last=MONDAY + 13)
    dated: list[tuple[str, dict, int, int]] = [
        ("a vow's schedule shields within its period", WITH_EVENINGS, MONDAY + 1, hm(20)),
        ("a vow's schedule does nothing after its last day", WITH_EVENINGS, MONDAY + 7, hm(20)),
        ("the next start is the vow's first window",
         policy([dict(EVENING, vowId="later")], vows=[vow("later", "Later", start=MONDAY + 3, last=MONDAY + 9)]),
         MONDAY, hm(20)),
        ("the window that starts on the last day runs to its end", policy([NIGHT], vows=[NIGHTS]),
         MONDAY + 5, hm(3)),
        ("the window that starts the evening before the first day does not count",
         policy([NIGHT], vows=[NIGHTS]), MONDAY + 2, hm(3)),
        ("a draft vow shields nothing", policy([EVENING], vows=[dict(EVENINGS, committedOn=None)]),
         MONDAY + 1, hm(20)),
        ("a vow ended early stops at once", policy([EVENING], vows=[dict(EVENINGS, endedEarlyOn=MONDAY + 1)]),
         MONDAY + 1, hm(20)),
        ("protection around the clock ends with the vow",
         policy([dict(ALWAYS, vowId="always")], vows=[always_vow]), MONDAY, hm(10)),
        ("an ongoing vow behaves like the policy's own schedules",
         policy([dict(OFFICE, vowId="ongoing")], vows=[ongoing]), MONDAY, hm(13)),
        ("one vow ending does not release another",
         policy([EVENING, dict(EVENING, id="evening2", vowId="later")],
                vows=[dict(EVENINGS, lastDay=MONDAY + 2), later_evenings]), MONDAY + 4, hm(20)),
        ("a vow and the policy's own schedule cover the same hour",
         policy([OFFICE, dict(OFFICE, id="office2", name="Office again", vowId="evenings")], vows=[EVENINGS]),
         MONDAY + 1, hm(13)),
        ("nothing is shielded before activation", policy([EVENING], vows=[EVENINGS], activated=False),
         MONDAY + 1, hm(20)),
    ]
    for name, p, day_number, minute in dated:
        out.append({"name": name, "policy": p, "day": day_number, "minuteOfDay": minute,
                    "expect": evaluate_on(p, day_number, minute)})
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

    # Blocked lists. The last element of each tuple is what the caller knows
    # about the lists' contents: [smaller, larger] pairs.
    with_social = policy([OFFICE, SLEEP], lists=[SOCIAL])
    on_social = policy([OFFICE_SOCIAL, SLEEP], lists=[SOCIAL])
    shadowed = policy([OFFICE, schedule("shadow", "Shadow", "custom", [window(WEEKDAYS, hm(9), hm(17))], slot=1)],
                      lists=[SOCIAL])
    nested = policy([OFFICE, DEEP_WORK], lists=[SOCIAL])
    shorter_deep = schedule("deep", "Deep work", "study", [window(WEEKDAYS, hm(10), hm(11))], slot=1)
    full = [blocked_list(slot, f"List {slot}") for slot in range(1, MAX_LISTS + 1)]
    listed: list[tuple[str, dict, dict, bool, list[list[int]]]] = [
        ("move a schedule to a smaller list", with_social,
         {"kind": "upsertSchedule", "schedule": OFFICE_SOCIAL}, False, []),
        ("move a schedule to a list known to contain its own", on_social,
         {"kind": "upsertSchedule", "schedule": OFFICE}, False, [[1, 0]]),
        ("move a schedule to the main list without knowing it is larger", on_social,
         {"kind": "upsertSchedule", "schedule": OFFICE}, False, []),
        ("shorten the larger list while a smaller one covers the same hours", shadowed,
         {"kind": "upsertSchedule", "schedule": shorter_office}, False, [[1, 0]]),
        ("shorten a smaller list inside hours a larger one covers", nested,
         {"kind": "upsertSchedule", "schedule": shorter_deep}, False, [[1, 0]]),
        ("shorten a smaller list without knowing the larger one contains it", nested,
         {"kind": "upsertSchedule", "schedule": shorter_deep}, False, []),
        ("delete a schedule on its own list", on_social,
         {"kind": "deleteSchedule", "scheduleId": "office"}, False, [[1, 0]]),
        ("pause a schedule on its own list", on_social,
         {"kind": "upsertSchedule", "schedule": dict(OFFICE_SOCIAL, isEnabled=False)}, False, []),
        ("add a schedule on a custom list", with_social,
         {"kind": "upsertSchedule", "schedule": DEEP_WORK}, False, []),
        ("schedule pointing at a list that does not exist", with_social,
         {"kind": "upsertSchedule", "schedule": dict(OFFICE, selectionSlot=4)}, False, []),
        ("schedule written with slot zero stays on the main list", base,
         {"kind": "upsertSchedule", "schedule": dict(OFFICE, selectionSlot=0)}, False, []),
        ("removals from a list no enabled schedule uses", with_social,
         {"kind": "replaceSelection", "intValue": 1}, True, []),
        ("removals from a custom list in use", on_social,
         {"kind": "replaceSelection", "intValue": 1}, True, []),
        ("removals from the main list when only a custom list is in use",
         policy([OFFICE_SOCIAL], lists=[SOCIAL]), {"kind": "replaceSelection"}, True, []),
        ("additions to a custom list in use", on_social,
         {"kind": "replaceSelection", "intValue": 1}, False, []),
        ("selection change for a list that does not exist", base,
         {"kind": "replaceSelection", "intValue": 5}, True, []),
        ("create a list", base, {"kind": "upsertSelectionList", "stringValue": "  Games "}, False, []),
        ("create a list when every slot is taken", policy([OFFICE], lists=full),
         {"kind": "upsertSelectionList", "stringValue": "One more"}, False, []),
        ("create a list with a name already in use", with_social,
         {"kind": "upsertSelectionList", "stringValue": "social"}, False, []),
        ("create a list with a blank name", base,
         {"kind": "upsertSelectionList", "stringValue": "   "}, False, []),
        ("create a list with too long a name", base,
         {"kind": "upsertSelectionList", "stringValue": "n" * 31}, False, []),
        ("list operation without a name", base, {"kind": "upsertSelectionList"}, False, []),
        ("rename a list", with_social,
         {"kind": "upsertSelectionList", "intValue": 1, "stringValue": "Feeds"}, False, []),
        ("rename a list that does not exist", with_social,
         {"kind": "upsertSelectionList", "intValue": 3, "stringValue": "Feeds"}, False, []),
        ("delete a list nothing uses", with_social, {"kind": "deleteSelectionList", "intValue": 1}, False, []),
        ("delete a list a schedule uses", on_social, {"kind": "deleteSelectionList", "intValue": 1}, False, []),
        ("delete a list only a paused schedule uses",
         policy([dict(OFFICE_SOCIAL, isEnabled=False), SLEEP], lists=[SOCIAL]),
         {"kind": "deleteSelectionList", "intValue": 1}, False, []),
        ("delete a list that does not exist", base, {"kind": "deleteSelectionList", "intValue": 2}, False, []),
        ("delete a list without saying which", with_social, {"kind": "deleteSelectionList"}, False, []),
    ]

    # Vows. The last element is the day the change is requested.
    draft = dict(EVENINGS, committedOn=None)
    with_draft = policy([OFFICE, EVENING], vows=[draft])
    paused_evening = policy([OFFICE, dict(EVENING, isEnabled=False)], vows=[EVENINGS])
    scheduled = policy([OFFICE, EVENING], vows=[dict(EVENINGS, startDay=MONDAY + 2, lastDay=MONDAY + 8)])
    mindful = vow("calm", "Calm evenings", mode="mindful", cooldown=0, start=MONDAY, last=MONDAY + 6)
    loose_focus = vow("loose", "Loose focus", mode="focus", cooldown=0, start=MONDAY, last=MONDAY + 6)
    timed_focus = vow("timed", "Timed focus", mode="focus", cooldown=120, start=MONDAY, last=MONDAY + 6)
    twin = vow("twin", "Twin", start=MONDAY, last=MONDAY + 6)
    week_long = vow("week", "Long week", start=MONDAY, last=MONDAY + 6, cooldown=10080)
    finished = dict(EVENINGS, startDay=MONDAY - 9, lastDay=MONDAY - 3)
    ended_yesterday = dict(NIGHTS, startDay=MONDAY - 5, lastDay=MONDAY - 1)
    on_social_vow = policy([OFFICE, dict(EVENING, selectionSlot=1)], lists=[SOCIAL],
                           vows=[dict(EVENINGS, startDay=MONDAY + 2, lastDay=MONDAY + 8)])
    on_social_finished = policy([OFFICE, dict(EVENING, selectionSlot=1)], lists=[SOCIAL], vows=[finished])

    def upsert(v: dict, **changes: Any) -> dict:
        return {"kind": "upsertVow", "vow": dict(v, **changes)}

    vowed: list[tuple[str, dict, dict, bool, list[list[int]], int]] = [
        ("make a draft vow", base, upsert(vow("new", "Prepare for my interview", committed=None, last=MONDAY + 13)),
         False, [], MONDAY),
        ("make a vow from a draft", with_draft, {"kind": "commitVow", "vowId": "evenings"}, False, [], MONDAY),
        ("make a vow that has no schedules", policy([OFFICE], vows=[draft]),
         {"kind": "commitVow", "vowId": "evenings"}, False, [], MONDAY),
        ("make a vow that would have started yesterday", with_draft,
         {"kind": "commitVow", "vowId": "evenings"}, False, [], MONDAY + 1),
        ("make a vow that is already made", WITH_EVENINGS, {"kind": "commitVow", "vowId": "evenings"},
         False, [], MONDAY),
        ("make a vow that does not exist", base, {"kind": "commitVow", "vowId": "nope"}, False, [], MONDAY),
        ("make a vow without saying which", base, {"kind": "commitVow"}, False, [], MONDAY),
        ("make a vow that starts a year ahead", policy([OFFICE, EVENING], vows=[
            dict(draft, startDay=MONDAY + 365, lastDay=MONDAY + 371)]),
         {"kind": "commitVow", "vowId": "evenings"}, False, [], MONDAY),
        ("make a vow that starts more than a year ahead", policy([OFFICE, EVENING], vows=[
            dict(draft, startDay=MONDAY + 366, lastDay=MONDAY + 372)]),
         {"kind": "commitVow", "vowId": "evenings"}, False, [], MONDAY),
        ("a year-long vow that starts a year ahead", policy([OFFICE, EVENING], vows=[
            dict(EVENINGS, startDay=MONDAY + 365, lastDay=MONDAY + 729)]),
         upsert(EVENINGS, startDay=MONDAY + 365, lastDay=MONDAY + 728), False, [], MONDAY),
        ("extend a vow", WITH_EVENINGS, upsert(EVENINGS, lastDay=MONDAY + 20), False, [], MONDAY),
        ("make a vow open-ended", WITH_EVENINGS, upsert(EVENINGS, lastDay=None), False, [], MONDAY),
        ("shorten a vow", WITH_EVENINGS, upsert(EVENINGS, lastDay=MONDAY + 3), False, [], MONDAY),
        ("shorten a vow whose schedules are paused", paused_evening, upsert(EVENINGS, lastDay=MONDAY + 3),
         False, [], MONDAY),
        ("give an open-ended vow an end", policy([EVENING], vows=[dict(EVENINGS, lastDay=None)]),
         upsert(EVENINGS, lastDay=MONDAY + 30), False, [], MONDAY),
        ("start a scheduled vow later", scheduled,
         upsert(EVENINGS, startDay=MONDAY + 4, lastDay=MONDAY + 8), False, [], MONDAY),
        ("start a scheduled vow sooner", scheduled,
         upsert(EVENINGS, startDay=MONDAY + 1, lastDay=MONDAY + 8), False, [], MONDAY),
        ("weaken a vow to focus", WITH_EVENINGS, upsert(EVENINGS, mode="focus"), False, [], MONDAY),
        ("weaken a vow to mindful", WITH_EVENINGS, upsert(EVENINGS, mode="mindful", cooldownMinutes=0),
         False, [], MONDAY),
        ("shorten a vow's cooldown", WITH_EVENINGS, upsert(EVENINGS, cooldownMinutes=60), False, [], MONDAY),
        ("strengthen focus to vow", policy([dict(EVENING, vowId="timed")], vows=[timed_focus]),
         upsert(timed_focus, mode="vow", cooldownMinutes=1440), False, [], MONDAY),
        ("rename a vow and rewrite its motivation", WITH_EVENINGS,
         upsert(EVENINGS, name="  Quiet evenings ", motivation=" For the family "), False, [], MONDAY),
        ("edit a draft freely", with_draft, upsert(draft, lastDay=MONDAY, mode="mindful", cooldownMinutes=0),
         False, [], MONDAY),
        ("move the end of a made vow into the past", WITH_EVENINGS, upsert(EVENINGS, lastDay=MONDAY - 1),
         False, [], MONDAY),
        ("move the start of a made vow into the past", scheduled,
         upsert(EVENINGS, startDay=MONDAY - 1, lastDay=MONDAY + 8), False, [], MONDAY),
        ("move the start of a made vow more than a year ahead", scheduled,
         upsert(EVENINGS, startDay=MONDAY + 366, lastDay=MONDAY + 370), False, [], MONDAY),
        ("edit a vow that has finished", policy([EVENING], vows=[finished]), upsert(finished, name="Again"),
         False, [], MONDAY),
        ("a vow cooldown out of range", WITH_EVENINGS, upsert(EVENINGS, cooldownMinutes=30), False, [], MONDAY),
        ("end a vow early", WITH_EVENINGS, {"kind": "endVow", "vowId": "evenings"}, False, [], MONDAY),
        ("end a vow that has not started", scheduled, {"kind": "endVow", "vowId": "evenings"}, False, [], MONDAY),
        ("end a mindful vow early applies at once", policy([dict(EVENING, vowId="calm")], vows=[mindful]),
         {"kind": "endVow", "vowId": "calm"}, False, [], MONDAY),
        ("end a focus vow without a cooldown", policy([dict(EVENING, vowId="loose")], vows=[loose_focus]),
         {"kind": "endVow", "vowId": "loose"}, False, [], MONDAY),
        ("end a focus vow with a cooldown", policy([dict(EVENING, vowId="timed")], vows=[timed_focus]),
         {"kind": "endVow", "vowId": "timed"}, False, [], MONDAY),
        ("end a draft", with_draft, {"kind": "endVow", "vowId": "evenings"}, False, [], MONDAY),
        ("end a vow that has finished", policy([EVENING], vows=[finished]),
         {"kind": "endVow", "vowId": "evenings"}, False, [], MONDAY),
        ("delete a draft", with_draft, {"kind": "deleteVow", "vowId": "evenings"}, False, [], MONDAY),
        ("delete a vow in force", WITH_EVENINGS, {"kind": "deleteVow", "vowId": "evenings"}, False, [], MONDAY),
        ("delete a vow that finished days ago", policy([OFFICE, EVENING], vows=[finished]),
         {"kind": "deleteVow", "vowId": "evenings"}, False, [], MONDAY),
        ("delete a vow whose last night is still running", policy([NIGHT], vows=[ended_yesterday]),
         {"kind": "deleteVow", "vowId": "nights"}, False, [], MONDAY),
        ("a vow stays strict with strict mode off", dict(WITH_EVENINGS, strictMode=False),
         upsert(EVENINGS, lastDay=MONDAY + 3), False, [], MONDAY),
        ("the policy's own schedules follow strict mode beside a vow", dict(WITH_EVENINGS, strictMode=False),
         {"kind": "upsertSchedule", "schedule": shorter_office}, False, [], MONDAY),
        ("shortening office beside a vow counts the same minutes", WITH_EVENINGS,
         {"kind": "upsertSchedule", "schedule": shorter_office}, False, [], MONDAY),
        ("move a schedule from the policy into a vow", WITH_EVENINGS,
         {"kind": "upsertSchedule", "schedule": dict(OFFICE, vowId="evenings")}, False, [], MONDAY),
        ("move a schedule out of a vow into the policy", WITH_EVENINGS,
         {"kind": "upsertSchedule", "schedule": schedule("evening", "Evening", "custom",
                                                          [window(ALL_DAYS, hm(19), hm(22))])},
         False, [], MONDAY),
        ("move a schedule from a strict vow into a mindful one", policy([EVENING], vows=[EVENINGS, mindful]),
         {"kind": "upsertSchedule", "schedule": dict(EVENING, vowId="calm")}, False, [], MONDAY),
        ("move a schedule between two equally strict vows", policy([EVENING], vows=[EVENINGS, twin]),
         {"kind": "upsertSchedule", "schedule": dict(EVENING, vowId="twin")}, False, [], MONDAY),
        ("add a schedule to a made vow", WITH_EVENINGS,
         {"kind": "upsertSchedule", "schedule": dict(STUDY, vowId="evenings")}, False, [], MONDAY),
        ("add a schedule to a finished vow", policy([OFFICE], vows=[finished]),
         {"kind": "upsertSchedule", "schedule": dict(STUDY, vowId="evenings")}, False, [], MONDAY),
        ("shorten a vow's schedule", WITH_EVENINGS,
         {"kind": "upsertSchedule", "schedule": dict(EVENING, windows=[window(ALL_DAYS, hm(20), hm(22))])},
         False, [], MONDAY),
        ("removing the removal guard waits for the strictest vow",
         policy([OFFICE, EVENING], strict=False, deny=True, vows=[EVENINGS]),
         {"kind": "setDenyAppRemoval", "boolValue": False}, False, [], MONDAY),
        ("removing the pin waits for the strictest vow", policy([OFFICE, EVENING], strict=False, vows=[EVENINGS]),
         {"kind": "removeAccountabilityPin", "boolValue": False}, False, [], MONDAY),
        ("forgotten pin recovery waits as long as a vow's cooldown", policy([OFFICE, dict(EVENING, vowId="week")],
                                                                            vows=[week_long]),
         {"kind": "removeAccountabilityPin", "boolValue": True}, False, [], MONDAY),
        ("removals from a list a scheduled vow uses", on_social_vow,
         {"kind": "replaceSelection", "intValue": 1}, True, [], MONDAY),
        ("removals from a list only a finished vow uses", on_social_finished,
         {"kind": "replaceSelection", "intValue": 1}, True, [], MONDAY),
        ("a vow without a payload", base, {"kind": "upsertVow"}, False, [], MONDAY),
    ]

    # Daily usage budgets. They only ever add shielding, so a new or lower
    # budget applies at once and a higher one, or removing one, waits.
    budgeted = policy([OFFICE, SLEEP], lists=[SOCIAL], budgets=[budget(1, 30)])
    budgeted_loose = dict(budgeted, strictMode=False)
    budgeted_only = policy([OFFICE], lists=[SOCIAL], budgets=[budget(1, 30)])
    vowed += [
        ("add a daily budget", with_social,
         {"kind": "upsertBudget", "budget": budget(1, 30)}, False, [], MONDAY),
        ("lower a daily budget", budgeted,
         {"kind": "upsertBudget", "budget": budget(1, 15)}, False, [], MONDAY),
        ("raise a daily budget", budgeted,
         {"kind": "upsertBudget", "budget": budget(1, 45)}, False, [], MONDAY),
        ("keep a daily budget as it is", budgeted,
         {"kind": "upsertBudget", "budget": budget(1, 30)}, False, [], MONDAY),
        ("remove a daily budget", budgeted, {"kind": "deleteBudget", "intValue": 1}, False, [], MONDAY),
        ("remove a daily budget with strict mode off", budgeted_loose,
         {"kind": "deleteBudget", "intValue": 1}, False, [], MONDAY),
        ("remove a budget that does not exist", with_social,
         {"kind": "deleteBudget", "intValue": 1}, False, [], MONDAY),
        ("a budget for a list that does not exist", base,
         {"kind": "upsertBudget", "budget": budget(4, 30)}, False, [], MONDAY),
        ("a budget below five minutes", with_social,
         {"kind": "upsertBudget", "budget": budget(1, 4)}, False, [], MONDAY),
        ("a budget without a payload", base, {"kind": "upsertBudget"}, False, [], MONDAY),
        ("removals from a list only a budget uses", budgeted_only,
         {"kind": "replaceSelection", "intValue": 1}, True, [], MONDAY),
        ("a list with a budget cannot be deleted", budgeted_only,
         {"kind": "deleteSelectionList", "intValue": 1}, False, [], MONDAY),
    ]

    out = []
    every = [(*s, [], MONDAY) for s in scenarios] + [(*s, MONDAY) for s in listed] + vowed
    for name, p, op, selection_reduces, supersets, today in every:
        try:
            expect: dict[str, Any] = dict(assess(op, p, selection_reduces, supersets, today), error=None)
        except Invalid as error:
            expect = {"error": error.code, "reasons": [], "removedMinutesPerWeek": 0, "delaySeconds": 0}
        out.append({"name": name, "policy": p, "operation": op, "selectionReduces": selection_reduces,
                    "listSupersets": supersets, "today": today, "expect": expect})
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
        ("schedules on their own lists", policy([OFFICE_SOCIAL, SLEEP], lists=[SOCIAL, GAMES])),
        ("eight lists allowed", policy([OFFICE], lists=[blocked_list(i, f"List {i}") for i in range(1, 9)])),
        ("nine lists", policy([OFFICE], lists=[blocked_list(min(i, 8), f"List {i}") for i in range(1, 10)])),
        ("list in slot zero", policy([OFFICE], lists=[blocked_list(0, "Main")])),
        ("list in slot nine", policy([OFFICE], lists=[blocked_list(9, "Too far")])),
        ("blank list name", policy([OFFICE], lists=[blocked_list(1, "  ")])),
        ("list name too long", policy([OFFICE], lists=[blocked_list(1, "n" * 31)])),
        ("list name at the limit", policy([OFFICE], lists=[blocked_list(1, "n" * 30)])),
        ("two lists in one slot", policy([OFFICE], lists=[blocked_list(1, "A"), blocked_list(1, "B")])),
        ("two lists with the same name", policy([OFFICE], lists=[blocked_list(1, "Social"), blocked_list(2, " social ")])),
        ("schedule on a list that does not exist", policy([OFFICE_SOCIAL], lists=[GAMES])),
        ("a list problem is reported before a schedule problem",
         policy([dict(OFFICE, name="")], lists=[blocked_list(1, "")])),
        ("a vow with its schedule", WITH_EVENINGS),
        ("an open-ended vow", policy([EVENING], vows=[dict(EVENINGS, lastDay=None)])),
        ("twelve vows allowed", policy([], vows=[vow(f"v{i}", f"Vow {i}") for i in range(12)])),
        ("thirteen vows", policy([], vows=[vow(f"v{i}", f"Vow {i}") for i in range(13)])),
        ("empty vow identifier", policy([], vows=[vow("", "Nameless")])),
        ("vow identifier too long", policy([], vows=[vow("v" * 65, "Long")])),
        ("blank vow name", policy([], vows=[vow("v", "  ")])),
        ("vow name too long", policy([], vows=[vow("v", "n" * 41)])),
        ("motivation at the limit", policy([], vows=[vow("v", "V", motivation="m" * 280)])),
        ("motivation too long", policy([], vows=[vow("v", "V", motivation="m" * 281)])),
        ("unknown mode", policy([], vows=[vow("v", "V", mode="strict")])),
        ("mindful with a cooldown", policy([], vows=[vow("v", "V", mode="mindful", cooldown=60)])),
        ("mindful without a cooldown", policy([], vows=[vow("v", "V", mode="mindful", cooldown=0)])),
        ("focus without a cooldown", policy([], vows=[vow("v", "V", mode="focus", cooldown=0)])),
        ("focus with too short a cooldown", policy([], vows=[vow("v", "V", mode="focus", cooldown=30)])),
        ("vow mode without a cooldown", policy([], vows=[vow("v", "V", mode="vow", cooldown=0)])),
        ("vow mode with too long a cooldown", policy([], vows=[vow("v", "V", cooldown=10081)])),
        ("last day before the first", policy([], vows=[vow("v", "V", start=MONDAY, last=MONDAY - 1)])),
        ("a single day", policy([], vows=[vow("v", "V", start=MONDAY, last=MONDAY)])),
        ("365 days allowed", policy([], vows=[vow("v", "V", start=MONDAY, last=MONDAY + 364)])),
        ("366 days", policy([], vows=[vow("v", "V", start=MONDAY, last=MONDAY + 365)])),
        ("a start before 1970", policy([], vows=[vow("v", "V", start=-1, last=None, committed=None)])),
        ("a start beyond the last day number", policy([], vows=[
            vow("v", "V", start=LAST_DAY_NUMBER + 1, last=None, committed=None)])),
        ("an early end beyond the last day number", policy([], vows=[
            vow("v", "V", ended=LAST_DAY_NUMBER + 1)])),
        ("two vows with one identifier", policy([], vows=[vow("v", "A"), vow("v", "B")])),
        ("schedule in a vow that does not exist", policy([EVENING])),
        ("schedules of a draft do not count towards activities", policy(
            [dict(s, vowId="d") for s in distinct_schedules(11)], vows=[vow("d", "Draft", committed=None)])),
        ("schedules of a made vow count towards activities", policy(
            [dict(s, vowId="m") for s in distinct_schedules(11)], vows=[vow("m", "Made")])),
        ("a vow problem is reported before a schedule problem",
         policy([dict(OFFICE, name="")], vows=[vow("v", "")])),
        ("a budget on the main list", policy([OFFICE], budgets=[budget(0, 30)])),
        ("budgets of five and of 720 minutes", policy([OFFICE], lists=[SOCIAL],
                                                     budgets=[budget(0, 5), budget(1, 720)])),
        ("a budget of more than twelve hours", policy([OFFICE], budgets=[budget(0, 721)])),
        ("a budget for a list that does not exist", policy([OFFICE], budgets=[budget(3, 30)])),
        ("two budgets for one list", policy([OFFICE], budgets=[budget(0, 30), budget(0, 60)])),
        ("the budget activity counts towards the limit", policy(
            distinct_schedules(10), budgets=[budget(0, 30)])),
        ("twenty windows without a budget are allowed", policy(distinct_schedules(10))),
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
        ("schedules of a draft vow are not registered",
         policy([OFFICE, EVENING], vows=[dict(EVENINGS, committedOn=None)])),
        ("schedules of a made vow are registered before it starts",
         policy([OFFICE, EVENING], vows=[dict(EVENINGS, startDay=MONDAY + 10, lastDay=MONDAY + 20)])),
        ("budgets share one daily activity, after the windows", policy(
            [OFFICE, SLEEP], lists=[SOCIAL], budgets=[budget(0, 30), budget(1, 20)])),
        ("a budget alone still needs its activity", policy([], budgets=[budget(0, 45)])),
    ]
    return [{"name": name, "policy": p, "activityNames": plan(p)} for name, p in scenarios]


def simulation_cases() -> list[dict]:
    late_study = schedule("study", "Study", "study", [window(TUE | THU, hm(16), hm(18))])
    gapped = schedule("evening", "Evening", "custom", [window(WEEKDAYS, hm(17, 20), hm(19))])
    shorter_office = schedule("office", "Office hours", "office", [window(WEEKDAYS, hm(10), hm(17))])
    many = [schedule(f"s{i}", f"S{i}", "custom", [window(MON, hm(i), hm(i, 20)), window(TUE, hm(i, 30), hm(i, 50))])
            for i in range(8)]

    def change(cid: str, day_index: int, minute: int, operation: dict | None) -> dict:
        return {"id": cid, "dayIndex": day_index, "minuteOfDay": minute, "operation": operation}

    scenarios: list[tuple[str, dict, list[dict], list[dict]]] = [
        ("office and sleep from a monday", policy([OFFICE, SLEEP]), week_from(0), []),
        ("the week can start on any day", policy([OFFICE, SLEEP]), week_from(4), []),
        ("one schedule outlasts another", policy([OFFICE, late_study]), week_from(0), []),
        ("a short gap between two schedules", policy([OFFICE, gapped]), week_from(0), []),
        ("nothing scheduled", policy([]), week_from(0), []),
        ("only paused schedules", policy([dict(OFFICE, isEnabled=False)]), week_from(2), []),
        ("always on", policy([ALWAYS]), week_from(0), []),
        ("a schedule that adds nothing of its own",
         policy([SLEEP, schedule("late", "Late", "custom", [window(ALL_DAYS, hm(23, 30), hm(1))])]), week_from(0), []),
        ("the same hours on two lists are not redundant",
         policy([OFFICE, schedule("shadow", "Shadow", "custom", [window(WEEKDAYS, hm(9), hm(17))], slot=1)],
                lists=[SOCIAL]), week_from(0), []),
        ("a schedule whose list is empty",
         policy([OFFICE_SOCIAL, SLEEP], lists=[blocked_list(1, "Social", counts())]), week_from(0), []),
        ("the main list is empty", policy([OFFICE], main=counts()), week_from(0), []),
        ("a pending change shortens office hours from wednesday noon", policy([OFFICE, SLEEP]), week_from(0),
         [change("c1", 2, hm(12), {"kind": "upsertSchedule", "schedule": shorter_office})]),
        ("a pending deletion that is already due applies from the start", policy([OFFICE, SLEEP]), week_from(0),
         [change("c1", 0, 0, {"kind": "deleteSchedule", "scheduleId": "office"})]),
        ("a pending change that no longer applies is dropped", policy([SLEEP]), week_from(0),
         [change("c1", 1, hm(8), {"kind": "deleteSchedule", "scheduleId": "office"})]),
        ("a pending change that does not touch the timetable", policy([OFFICE]), week_from(0),
         [change("c1", 3, hm(9, 30), None)]),
        ("two pending changes in order", policy([OFFICE, SLEEP]), week_from(0), [
            change("later", 4, hm(6), {"kind": "deleteSchedule", "scheduleId": "sleep"}),
            change("sooner", 1, hm(9), {"kind": "upsertSchedule", "schedule": shorter_office}),
        ]),
        ("clocks go forward on sunday night", policy([SLEEP]),
         [day(5), day(6, skipped=[120, 180]), *[day(d) for d in range(5)]], []),
        ("clocks go back on sunday night", policy([SLEEP]),
         [day(5), day(6, repeated=[60, 120]), *[day(d) for d in range(5)]], []),
        ("the skipped hour lies outside every schedule", policy([OFFICE]),
         [day(6, skipped=[120, 180]), *[day(d) for d in range(6)]], []),
        ("many distinct time pairs approach the monitoring limit", policy(many), week_from(0), []),
        ("a single day", policy([OFFICE, SLEEP]), [day(0)], []),
        ("calendar days without vows", policy([OFFICE, SLEEP]), calendar_week(MONDAY), []),
        ("a vow that starts mid-week", policy([OFFICE, EVENING], vows=[dict(EVENINGS, startDay=MONDAY + 3,
                                                                             lastDay=MONDAY + 5)]),
         calendar_week(MONDAY), []),
        ("a vow's last night runs into the next morning", policy([NIGHT], vows=[dict(NIGHTS, lastDay=MONDAY + 2)]),
         calendar_week(MONDAY), []),
        ("a draft vow shows nothing", policy([EVENING], vows=[dict(EVENINGS, committedOn=None)]),
         calendar_week(MONDAY), []),
        ("an open-ended vow", policy([EVENING], vows=[dict(EVENINGS, lastDay=None)]), calendar_week(MONDAY), []),
        ("a vow ending early from wednesday", WITH_EVENINGS, calendar_week(MONDAY),
         [change("c1", 2, hm(10), {"kind": "endVow", "vowId": "evenings"})]),
        ("a vow starting part-way through the days shown", policy([EVENING], vows=[EVENINGS]),
         calendar_week(MONDAY - 3), []),
        ("budgets are pointed out, since usage is unknown",
         policy([OFFICE], lists=[SOCIAL], budgets=[budget(0, 30), budget(1, 20)]), week_from(0), []),
    ]
    # Calendar days give the same answer as weekdays for a policy without vows.
    plain = simulate(policy([OFFICE, SLEEP]), week_from(0), [])
    assert simulate(policy([OFFICE, SLEEP]), calendar_week(MONDAY), []) == plain
    return [{"name": name, "policy": p, "days": days, "changes": changes, "expect": simulate(p, days, changes)}
            for name, p, days, changes in scenarios]


def vow_cases() -> list[dict]:
    """The state of each vow on a given day, and what settling files away."""
    def pending(target: str, kind: str) -> dict:
        return {"targetKey": target, "kind": kind}

    scenarios: list[tuple[str, dict, list[dict], int]] = [
        ("a draft", policy([EVENING], vows=[dict(EVENINGS, committedOn=None)]), [], MONDAY),
        ("made but not started", policy([EVENING], vows=[dict(EVENINGS, startDay=MONDAY + 1)]), [], MONDAY),
        ("active on its first day", WITH_EVENINGS, [], MONDAY),
        ("active on its last day", WITH_EVENINGS, [], MONDAY + 6),
        ("completed the day after", WITH_EVENINGS, [], MONDAY + 7),
        ("an open-ended vow stays active", policy([EVENING], vows=[dict(EVENINGS, lastDay=None)]), [], MONDAY + 400),
        ("ended early", policy([EVENING], vows=[dict(EVENINGS, endedEarlyOn=MONDAY + 2)]), [], MONDAY + 2),
        ("an early end waiting", WITH_EVENINGS, [pending("vow:evenings", "endVow")], MONDAY + 1),
        ("a change to the vow waiting", WITH_EVENINGS, [pending("vow:evenings", "upsertVow")], MONDAY + 1),
        ("a change to one of its schedules waiting", WITH_EVENINGS, [pending("schedule:evening", "upsertSchedule")],
         MONDAY + 1),
        ("a waiting change elsewhere does not count", WITH_EVENINGS, [pending("schedule:office", "deleteSchedule")],
         MONDAY + 1),
        ("a scheduled vow with a change waiting",
         policy([EVENING], vows=[dict(EVENINGS, startDay=MONDAY + 3, lastDay=MONDAY + 9)]),
         [pending("vow:evenings", "upsertVow")], MONDAY),
        ("not settled on its last day", WITH_EVENINGS, [], MONDAY + 6),
        ("not settled the day after, when its last window may still run", WITH_EVENINGS, [], MONDAY + 7),
        ("settled two days after its last day", WITH_EVENINGS, [], MONDAY + 8),
        ("ended early today is not settled yet", policy([OFFICE, EVENING], vows=[dict(EVENINGS, endedEarlyOn=MONDAY)]),
         [], MONDAY),
        ("ended early yesterday is settled", policy([OFFICE, EVENING], vows=[dict(EVENINGS, endedEarlyOn=MONDAY - 1)]),
         [], MONDAY),
        ("several vows settle independently",
         policy([OFFICE, EVENING, NIGHT], vows=[dict(EVENINGS, startDay=MONDAY - 20, lastDay=MONDAY - 10), NIGHTS]),
         [], MONDAY),
        ("a draft never settles", policy([EVENING], vows=[dict(EVENINGS, committedOn=None, lastDay=MONDAY - 9,
                                                                startDay=MONDAY - 10)]), [], MONDAY),
        ("settling keeps what was settled before",
         policy([OFFICE], vows=[dict(EVENINGS, startDay=MONDAY - 20, lastDay=MONDAY - 10, archivedSchedules=[EVENING])]),
         [], MONDAY),
    ]
    out = []
    for name, p, waiting, today in scenarios:
        states = {v["id"]: vow_state(p, v, waiting, today) for v in vows_of(p)}
        out.append({"name": name, "policy": p, "pending": waiting, "today": today,
                    "expect": {"states": states, "settled": settle(p, today)}})
    return out


def integrity_cases() -> list[dict]:
    shielding = [slot_fact(0, referenced=True, items=4, shield=True)]
    two_lists = [slot_fact(0, referenced=True, items=4, shield=True), slot_fact(1, referenced=True, items=2)]
    scenarios: list[tuple[str, dict]] = [
        ("healthy and waiting for the next window", facts()),
        ("healthy and active, no shield seen yet",
         facts(intendedSlots=[0], slots=shielding, secondsSinceWindowStart=600)),
        ("active with a shield seen in this window",
         facts(intendedSlots=[0], slots=shielding, secondsSinceWindowStart=600, secondsSinceShieldSeen=120)),
        ("active with a shield last seen before this window",
         facts(intendedSlots=[0], slots=shielding, secondsSinceWindowStart=600, secondsSinceShieldSeen=90000)),
        ("activated but nothing scheduled", facts(nextStartKnown=False, monitoringPlanned=[], monitoringRegistered=[])),
        ("not activated yet", facts(activated=False, monitoringPlanned=[], monitoringRegistered=[],
                                    slots=[slot_fact(0, items=4)])),
        ("access never requested", facts(authorization="notDetermined")),
        ("access denied", facts(authorization="denied")),
        ("access revoked while a window is open",
         facts(authorization="revoked", intendedSlots=[0], slots=[slot_fact(0, referenced=True, items=4, voided=True)])),
        ("screen time restricted on the device", facts(authorization="restricted")),
        ("family controls unavailable", facts(authorization="unavailable")),
        ("build without the entitlement", facts(authorization="missingEntitlement")),
        ("environment that cannot enforce", facts(authorization="unsupportedEnvironment")),
        ("the simulator", facts(isSimulator=True)),
        ("no shared storage", facts(appGroupAvailable=False, policy="missing")),
        ("policy file corrupt", facts(policy="corrupt", slots=shielding)),
        ("policy missing while a shield is up", facts(policy="missing", activated=False, slots=shielding)),
        ("policy missing on a fresh install", facts(policy="missing", activated=False, monitoringPlanned=[],
                                                    monitoringRegistered=[], slots=[slot_fact(0)])),
        ("policy missing with a shield left by an older version",
         facts(policy="missing", activated=False, legacyShieldApplied=True, slots=[slot_fact(0)])),
        ("policy read from the backup copy", facts(policy="recoveredFromBackup")),
        ("the main list is empty", facts(slots=[slot_fact(0, referenced=True)])),
        ("a custom list is empty", facts(slots=[slot_fact(0, referenced=True, items=4), slot_fact(1, referenced=True)])),
        ("an unused list being empty is not a problem",
         facts(slots=[slot_fact(0, referenced=True, items=4), slot_fact(1)])),
        ("tokens voided by a revocation that has since been undone",
         facts(slots=[slot_fact(0, referenced=True, items=4, voided=True)])),
        ("a shield that should be up is not", facts(intendedSlots=[0], slots=[slot_fact(0, referenced=True, items=4)])),
        ("one of two lists is not shielded", facts(intendedSlots=[0, 1], slots=two_lists)),
        ("a shield is up outside every window", facts(slots=shielding)),
        ("a shield left by an older version", facts(legacyShieldApplied=True)),
        ("a planned activity is not registered", facts(monitoringRegistered=[])),
        ("an activity is registered that the plan no longer has",
         facts(monitoringRegistered=["sv.w.0540.1020", "sv.w.0600.0660"])),
        ("registration reported a failure", facts(monitoringFailures=1)),
        ("registrations predate the current policy", facts(monitoringUpToDate=False)),
        ("the device clock looks wrong", facts(clockSuspicious=True, intendedSlots=[0], slots=shielding)),
        ("the time zone changed today", facts(timeZoneGrace=True)),
        ("the monitor was late once", facts(missedBoundaries=1)),
        ("the monitor has not run for three boundaries", facts(missedBoundaries=3)),
        ("an extension recorded errors", facts(recentExtensionErrors=2)),
        ("a change is due but has not been applied", facts(pendingDue=1)),
        ("several problems at once", facts(authorization="approved", monitoringRegistered=[], missedBoundaries=4,
                                           slots=[slot_fact(0, referenced=True)], clockSuspicious=True)),
        ("problems are not judged while access is missing",
         facts(authorization="denied", monitoringRegistered=[], pendingDue=2, intendedSlots=[0],
               slots=[slot_fact(0, referenced=True, items=4)])),
    ]
    return [{"name": name, "facts": i, "expect": integrity(i)} for name, i in scenarios]


def main() -> None:
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "test_vectors"))
    os.makedirs(root, exist_ok=True)
    files = {
        "coverage_cases.json": coverage_cases(),
        "evaluation_cases.json": evaluation_cases(),
        "strict_cases.json": strict_cases(),
        "validation_cases.json": validation_cases(),
        "planner_cases.json": planner_cases(),
        "simulation_cases.json": simulation_cases(),
        "integrity_cases.json": integrity_cases(),
        "vow_cases.json": vow_cases(),
    }
    for name, cases in files.items():
        path = os.path.join(root, name)
        with open(path, "w", encoding="utf-8", newline="\n") as handle:
            json.dump({"cases": cases}, handle, indent=1, sort_keys=True)
            handle.write("\n")
        print(f"wrote {len(cases):3d} cases -> test_vectors/{name}")


if __name__ == "__main__":
    main()
