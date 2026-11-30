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
MAX_LISTS = 8
MAX_LIST_NAME = 30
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


def schedule(sid: str, name: str, kind: str, windows: list[dict], enabled: bool = True,
             slot: int | None = None) -> dict:
    s = {"id": sid, "name": name, "kind": kind, "isEnabled": enabled, "windows": windows}
    if slot is not None:
        s["selectionSlot"] = slot
    return s


def counts(applications: int = 0, categories: int = 0, web_domains: int = 0) -> dict[str, int]:
    return {"applications": applications, "categories": categories, "webDomains": web_domains}


def blocked_list(slot: int, name: str, items: dict[str, int] | None = None) -> dict:
    """A named blocked list. Slot 0, the main list, always exists and is not listed."""
    return {"slot": slot, "name": name, "counts": items if items is not None else counts(2)}


def policy(schedules: list[dict], *, activated: bool = True, strict: bool = True,
           cooldown: int = 1440, deny: bool = False, lists: list[dict] | None = None,
           main: dict[str, int] | None = None) -> dict:
    return {
        "activated": activated,
        "strictMode": strict,
        "cooldownMinutes": cooldown,
        "denyAppRemoval": deny,
        "schedules": schedules,
        "selectionLists": lists or [],
        "selectionCounts": main if main is not None else counts(3, 1),
    }


def slot_of(s: dict) -> int:
    """The blocked list a schedule shields. No value, or 0, means the main list."""
    return s.get("selectionSlot") or 0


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


def validate_policy(p: dict) -> None:
    if len(p["schedules"]) > MAX_SCHEDULES:
        raise Invalid("too_many_schedules")
    if len({s["id"] for s in p["schedules"]}) != len(p["schedules"]):
        raise Invalid("duplicate_schedule_id")
    validate_lists(p["selectionLists"])
    known = {0} | {entry["slot"] for entry in p["selectionLists"]}
    for s in p["schedules"]:
        validate_schedule(s)
        if slot_of(s) not in known:
            raise Invalid("unknown_selection_list")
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
        if not s.get("selectionSlot"):
            # The main list is written as "no slot".
            s.pop("selectionSlot", None)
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
        if any(slot_of(s) == slot for s in nxt["schedules"]):
            raise Invalid("list_in_use")
        nxt["selectionLists"] = [entry for entry in nxt["selectionLists"] if entry["slot"] != slot]
    elif kind == "replaceSelection":
        slot = op.get("intValue") or 0
        if slot != 0 and not any(entry["slot"] == slot for entry in nxt["selectionLists"]):
            raise Invalid("unknown_selection_list")
    elif kind == "removeAccountabilityPin":
        pass
    else:
        raise AssertionError(kind)
    validate_policy(nxt)
    return nxt


def slot_coverage(p: dict, slot: int) -> list[bool]:
    """Minutes in which the enabled schedules shield the list in `slot`."""
    return coverage([w for s in p["schedules"] if s["isEnabled"] and slot_of(s) == slot
                     for w in s["windows"]])


def enabled_slots(p: dict) -> list[int]:
    return sorted({slot_of(s) for s in p["schedules"] if s["isEnabled"]})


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


def assess(op: dict, p: dict, selection_reduces: bool,
           supersets: list[list[int]] | None = None) -> dict[str, Any]:
    nxt = applying(op, p)
    reasons: list[str] = []
    removed = 0
    kind = op["kind"]
    if kind in ("upsertSchedule", "deleteSchedule"):
        removed = removed_minutes(p, nxt, supersets or [])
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
        # Taking items off a list only weakens anything if a schedule uses it.
        if selection_reduces and (op.get("intValue") or 0) in enabled_slots(p):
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
        "activeKinds": [], "activeSlots": [], "activeScheduleNames": [], "minutesUntilRelease": None,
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


# --------------------------------------------------------------------------
# Policy simulator
# --------------------------------------------------------------------------
SHORT_GAP_MINUTES = 30
CAPACITY_WARNING = 16


def day(weekday: int, skipped: list[int] | None = None, repeated: list[int] | None = None) -> dict:
    """One calendar day of a simulation.

    `skipped` is a [from, to) range of wall-clock minutes that does not happen
    (clocks go forward); `repeated` is a range that happens twice (clocks go
    back). The platform works these out from the real time zone and hands them
    in, so that this code needs no time-zone database.
    """
    return {"weekday": weekday, "skipped": skipped, "repeated": repeated}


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
            if s["isEnabled"]:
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
                        in_force = applying(operation, in_force)
                        alters = operation["kind"] in ("upsertSchedule", "deleteSchedule")
                        rebuild()
                    except Invalid:
                        notes.append({"code": "change_dropped", "dayIndex": change["dayIndex"],
                                      "minuteOfDay": change["minuteOfDay"], "changeId": change["id"]})
                markers.append({"changeId": change["id"], "dayIndex": change["dayIndex"],
                                "minuteOfDay": change["minuteOfDay"], "altersTimeline": alters})
            minute_of_week = entry["weekday"] * DAY + minute
            active.append(tuple(key for key, bits in cached if bits[minute_of_week]))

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
    enabled = [s for s in p["schedules"] if s["isEnabled"]]
    for s in enabled:
        own = coverage(s["windows"])
        others = coverage([w for o in enabled if o["id"] != s["id"] and slot_of(o) == slot_of(s)
                           for w in o["windows"]])
        if all(others[m] for m in range(WEEK) if own[m]):
            notes.append({"code": "redundant_schedule", "scheduleId": s["id"]})
    for s in enabled:
        if list_items(p, slot_of(s)) == 0:
            notes.append({"code": "list_empty", "scheduleId": s["id"], "slot": slot_of(s)})
    required = len(plan(p))
    if required >= CAPACITY_WARNING:
        notes.append({"code": "capacity_high", "count": required})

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

    out = []
    for name, p, op, selection_reduces, supersets in [(*s, []) for s in scenarios] + listed:
        try:
            expect: dict[str, Any] = dict(assess(op, p, selection_reduces, supersets), error=None)
        except Invalid as error:
            expect = {"error": error.code, "reasons": [], "removedMinutesPerWeek": 0, "delaySeconds": 0}
        out.append({"name": name, "policy": p, "operation": op, "selectionReduces": selection_reduces,
                    "listSupersets": supersets, "expect": expect})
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
    ]
    return [{"name": name, "policy": p, "days": days, "changes": changes, "expect": simulate(p, days, changes)}
            for name, p, days, changes in scenarios]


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
    }
    for name, cases in files.items():
        path = os.path.join(root, name)
        with open(path, "w", encoding="utf-8", newline="\n") as handle:
            json.dump({"cases": cases}, handle, indent=1, sort_keys=True)
            handle.write("\n")
        print(f"wrote {len(cases):3d} cases -> test_vectors/{name}")


if __name__ == "__main__":
    main()
