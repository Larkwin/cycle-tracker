#!/usr/bin/env python3
"""Consistency check for the shared transition fixtures in this folder.

Run from the repo root:

    python3 fixtures/transitions/check_fixtures.py

Standard library only. It checks that:

- every *.json file in this folder parses;
- every fixture validates against transition-fixture.schema.json, when the
  optional `jsonschema` package is installed (skipped with a note otherwise);
- the invite and delete-saga tables have exactly one row per state and event
  (and time class for invites), and keep the invariants of design
  Properties 24 and 33;
- every scenario step agrees with its table (invite, delete saga) or with a
  small reference model (grant ledger);
- every invite scenario the service replays also agrees with a small model of
  the Sharing Service's invite writes (design.md, "The writes that carry the
  rules" and "Repeated writes"), and the service-only events, fields and
  stored checks appear only in service-only scenarios;
- scenario ids are unique across files.

This lints the fixtures themselves. It is not part of the app or the service.
"""

from __future__ import annotations

import copy
import json
import sys
from datetime import datetime, timedelta
from itertools import count
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCHEMA_NAME = "transition-fixture.schema.json"
CATEGORY_ORDER = [
    "cycleAndPrediction",
    "bleedDays",
    "moodAndEnergy",
    "painAndSymptoms",
    "sexualActivityAndSexDrive",
    "medicationAndHormones",
    "notes",
]

errors: list[str] = []


def fail(where: str, message: str) -> None:
    errors.append(f"{where}: {message}")


def key(value) -> str:
    return json.dumps(value, sort_keys=True)


def instant(text: str) -> datetime:
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


# ---------------------------------------------------------------- loading


def load_all() -> dict[str, dict]:
    docs = {}
    for path in sorted(HERE.glob("*.json")):
        try:
            docs[path.name] = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            fail(path.name, f"invalid JSON: {exc}")
    return docs


def validate_schema(docs: dict[str, dict]) -> None:
    try:
        import jsonschema  # type: ignore
    except ImportError:
        print("note: jsonschema is not installed, so schema validation was skipped")
        return
    schema = docs.get(SCHEMA_NAME)
    if schema is None:
        fail(SCHEMA_NAME, "missing")
        return
    jsonschema.Draft202012Validator.check_schema(schema)
    validator = jsonschema.Draft202012Validator(schema)
    for name, doc in docs.items():
        if name == SCHEMA_NAME:
            continue
        for err in validator.iter_errors(doc):
            path = "/".join(str(p) for p in err.absolute_path)
            fail(name, f"schema: at /{path}: {err.message[:300]}")


# ---------------------------------------------------------------- invite

INVITE_STATES = (
    [{"kind": "pending", "failedBinds": f} for f in range(3)]
    + [{"kind": "bound", "failedBinds": f} for f in range(3)]
    + [{"kind": "active"}, {"kind": "dead"}]
)
INVITE_EVENTS = [
    {"type": "redeem"},
    {"type": "ownerReject"},
    {"type": "ownerApprove", "macValid": True},
    {"type": "ownerApprove", "macValid": False},
    {"type": "ownerRevokeInvite"},
]
TIME_CLASSES = ["beforeExpiry", "atOrAfterExpiry"]
DEAD = {"kind": "dead"}
APPROVE_VALID = {"type": "ownerApprove", "macValid": True}
CLIENT_INVITE_EVENTS = {key(e) for e in INVITE_EVENTS}
OWNER_EVENTS = {"ownerReject", "ownerApprove", "ownerRevokeInvite", "ownerCreate"}


def replay_invite_table(where: str, sc: dict, rows: dict) -> list[bool]:
    """Replays a client scenario through the table. Returns whether each step was applied."""
    ctx_expires = instant(sc["context"]["expiresAt"])
    state = sc["initial"]
    applied: list[bool] = []
    for n, step in enumerate(sc["steps"]):
        if state["kind"] == "absent":
            got, out = state, "refused"
        else:
            t = "beforeExpiry" if instant(step["now"]) < ctx_expires else "atOrAfterExpiry"
            row = rows.get((key(state), key(step["event"]), t))
            if row is None:
                fail(where, f"step {n}: no table row for {key(state)} + {key(step['event'])} at {t}")
                break
            got, out = row["to"], row["outcome"]
        exp = step["expect"]
        if key(got) != key(exp["state"]) or out != exp["outcome"]:
            fail(where, f"step {n}: table gives {key(got)} {out}, fixture expects {key(exp['state'])} {exp['outcome']}")
        state = exp["state"]
        applied.append(out == "applied")
    return applied


def service_invite_view(inv: dict | None, now: datetime, expires: datetime) -> dict:
    """The stored invite in the fixture's terms. An expired invite is dead in effect."""
    if inv is None:
        return {"kind": "absent"}
    kind = inv["kind"]
    if kind == "dead" or (kind in ("pending", "bound") and now >= expires) or (kind == "active" and now >= inv["ttl"]):
        return DEAD
    if kind == "active":
        return {"kind": "active"}
    return {"kind": kind, "failedBinds": inv["failedBinds"]}


def replay_invite_service(where: str, sc: dict, constants: dict) -> list[bool]:
    """Replays a service scenario through a small model of the service's invite
    writes. It tracks which redeem (bindMac) the invite holds, so it can check
    the repeats, the bindMac matches and `expect.stored`. Returns whether each
    step was applied."""
    ctx = sc["context"]
    owner, expires = ctx["owner"], instant(ctx["expiresAt"])
    pick_up = timedelta(seconds=constants["pickUpSeconds"])
    initial = sc["initial"]
    if initial["kind"] == "absent":
        inv = None
    elif initial["kind"] == "pending":
        inv = {"kind": "pending", "failedBinds": initial["failedBinds"], "recipient": None, "mac": None, "ttl": expires, "approve": None}
    else:
        fail(where, "a service scenario starts pending or absent, which the service replay reaches through the API")
        return []
    macs = count(1)
    grants = count(1)
    last_redeem: dict[str, int] = {}
    last_reject: int | None = None
    last_approve: tuple[int, int] | None = None
    applied: list[bool] = []

    def held_mac() -> int:
        return inv["mac"] if inv is not None and inv["mac"] is not None else next(macs)

    for n, step in enumerate(sc["steps"]):
        now, actor, ev = instant(step["now"]), step["actor"], step["event"]
        t, repeat, mismatched = ev["type"], ev.get("repeat", False), ev.get("bindMac") == "mismatched"
        ok = False
        if t == "redeem":
            if repeat:
                if actor not in last_redeem:
                    fail(where, f"step {n}: a repeat redeem needs an earlier redeem by {actor}")
                    break
                mac = last_redeem[actor]
            else:
                mac = last_redeem[actor] = next(macs)
            if inv is not None and inv["kind"] == "pending" and now < expires and actor != owner:
                inv.update(kind="bound", recipient=actor, mac=mac)
                ok = True
            elif inv is not None and inv["recipient"] == actor and inv["mac"] == mac:
                ok = (inv["kind"] == "bound" and now < expires) or (inv["kind"] == "active" and now < inv["ttl"])
        elif t == "ownerReject" or (t == "ownerApprove" and not ev["macValid"]):
            if repeat:
                if last_reject is None:
                    fail(where, f"step {n}: a repeat reject needs an earlier reject")
                    break
                mac = last_reject
            else:
                mac = last_reject = next(macs) if mismatched else held_mac()
            if inv is not None and inv["kind"] == "bound" and now < expires and inv["mac"] == mac:
                failed = inv["failedBinds"] + 1
                inv.update(
                    kind="dead" if failed >= constants["maxFailedBinds"] else "pending",
                    failedBinds=failed,
                    recipient=None,
                    mac=None,
                )
                ok = True
        elif t == "ownerApprove":
            if repeat:
                if last_approve is None:
                    fail(where, f"step {n}: a repeat approve needs an earlier approve")
                    break
                approve = last_approve
            else:
                approve = last_approve = (next(grants), next(macs) if mismatched else held_mac())
            if inv is not None and inv["kind"] == "active" and inv["approve"] == approve:
                ok = True
            elif inv is not None and inv["kind"] == "bound" and now < expires and inv["mac"] == approve[1]:
                inv.update(kind="active", approve=approve, ttl=now + pick_up)
                ok = True
        elif t == "ownerRevokeInvite":
            if inv is not None and inv["kind"] in ("pending", "bound") and now < expires:
                inv.update(kind="dead", recipient=None, mac=None)
                ok = True
        elif t == "ownerCreate":
            if inv is None:
                fail(where, f"step {n}: ownerCreate repeats the create, so the invite must exist")
                break
            ok = True
        elif t == "read":
            usable = inv is not None and (
                (inv["kind"] in ("pending", "bound") and now < expires) or (inv["kind"] == "active" and now < inv["ttl"])
            )
            ok = usable and actor in (owner, inv["recipient"])
        else:
            fail(where, f"step {n}: the service model has no event {t}")
            break

        got, out = service_invite_view(inv, now, expires), "applied" if ok else "refused"
        exp = step["expect"]
        if key(got) != key(exp["state"]) or out != exp["outcome"]:
            fail(where, f"step {n}: the service model gives {key(got)} {out}, fixture expects {key(exp['state'])} {exp['outcome']}")
            break
        stored = exp.get("stored")
        if stored is not None:
            if inv is None:
                fail(where, f"step {n}: stored checks need a stored invite")
            elif "recipient" in stored and stored["recipient"] != inv["recipient"]:
                fail(where, f"step {n}: stored.recipient should be {inv['recipient']}")
            elif "ttl" in stored and instant(stored["ttl"]) != inv["ttl"]:
                fail(where, f"step {n}: stored.ttl should be {inv['ttl'].isoformat()}")
        applied.append(ok)
    return applied


def check_concurrent(where: str, sc: dict, applied: list[bool]) -> None:
    conc = sc.get("concurrent")
    if not conc or len(applied) != len(sc["steps"]):
        return
    if any(i >= len(sc["steps"]) for i in conc["steps"]):
        fail(where, "concurrent.steps refers to a missing step")
    elif sorted(conc["steps"]) != list(range(min(conc["steps"]), max(conc["steps"]) + 1)):
        fail(where, "concurrent.steps must be consecutive steps")
    elif sum(applied[i] for i in conc["steps"]) != conc["expectApplied"]:
        fail(where, "concurrent.expectApplied does not match the steps' outcomes")


def check_invite(name: str, doc: dict) -> None:
    table = doc["table"]
    rows: dict[tuple, dict] = {}
    for i, row in enumerate(table["rows"]):
        k = (key(row["from"]), key(row["event"]), row["time"])
        if k in rows:
            fail(name, f"table row {i} duplicates an earlier row")
        rows[k] = row
    for s in INVITE_STATES:
        for e in INVITE_EVENTS:
            for t in TIME_CLASSES:
                if (key(s), key(e), t) not in rows:
                    fail(name, f"table has no row for {key(s)} + {key(e)} at {t}")
    if len(rows) != len(INVITE_STATES) * len(INVITE_EVENTS) * len(TIME_CLASSES):
        fail(name, f"table has {len(rows)} distinct rows, expected 80")

    expires = instant(table["expiresAt"])
    if not instant(table["probeTimes"]["beforeExpiry"]) < expires:
        fail(name, "probeTimes.beforeExpiry must be before expiresAt")
    if not instant(table["probeTimes"]["atOrAfterExpiry"]) >= expires:
        fail(name, "probeTimes.atOrAfterExpiry must be at or after expiresAt")

    # Property 24 invariants on the table.
    for row in rows.values():
        frm, ev, t, to, out = row["from"], row["event"], row["time"], row["to"], row["outcome"]
        where = f"{name} table {key(frm)} + {key(ev)} at {t}"
        if frm["kind"] in ("active", "dead") and (to != frm or out != "refused"):
            fail(where, "active and dead must be absorbing and refuse every event")
        if to["kind"] == "active" and frm["kind"] != "active":
            if not (frm["kind"] == "bound" and ev == APPROVE_VALID and t == "beforeExpiry"):
                fail(where, "active is reachable only from bound by a valid approve before expiry")
        if t == "atOrAfterExpiry" and frm["kind"] in ("pending", "bound") and (to != DEAD or out != "refused"):
            fail(where, "an event at or after expiry must kill the invite and be refused")
        if t == "beforeExpiry" and out == "refused" and to != frm:
            fail(where, "a refused event before expiry must not change the state")

    constants = doc["constants"]
    lifetime = constants["lifetimeSeconds"]
    for sc in doc["scenarios"]:
        where = f"{name} scenario {sc['id']}"
        ctx = sc["context"]
        ctx_expires = instant(ctx["expiresAt"])
        if (ctx_expires - instant(ctx["createdAt"])).total_seconds() != lifetime:
            fail(where, "expiresAt - createdAt must equal constants.lifetimeSeconds")
        if sc["initial"]["kind"] == "absent" and sc["appliesTo"] != ["service"]:
            fail(where, "an absent initial state is for service-only scenarios")
        client = "client" in sc["appliesTo"]
        previous = None
        for n, step in enumerate(sc["steps"]):
            now = instant(step["now"])
            if previous is not None and now < previous:
                fail(where, f"step {n}: now goes backwards")
            previous = now
            ev_type = step["event"]["type"]
            if ev_type in OWNER_EVENTS and step["actor"] != ctx["owner"]:
                fail(where, f"step {n}: owner events must have actor == context.owner")
            if ev_type == "redeem" and step["actor"] == ctx["owner"]:
                fail(where, f"step {n}: the owner cannot be the redeemer")
            if client and (key(step["event"]) not in CLIENT_INVITE_EVENTS or "stored" in step["expect"]):
                fail(where, f"step {n}: a scenario the client replays uses only client events, and no stored checks")
        if client:
            check_concurrent(where, sc, replay_invite_table(where, sc, rows))
        if "service" in sc["appliesTo"]:
            check_concurrent(where, sc, replay_invite_service(where, sc, constants))


# ---------------------------------------------------------------- grant ledger


def live(state: dict, grant: dict) -> bool:
    owner = state["accounts"][grant["owner"]]
    return (
        not grant["revoked"]
        and grant["generation"] == owner["generation"]
        and owner["status"] == "active"
    )


def can_read(state: dict, viewer: str, grant_id: str) -> bool:
    grant = state["grants"].get(grant_id)
    return grant is not None and grant["viewer"] == viewer and live(state, grant)


def ledger_apply(state: dict, ev: dict) -> dict:
    s = copy.deepcopy(state)
    accounts, grants = s["accounts"], s["grants"]

    def active(account: str) -> bool:
        return accounts[account]["status"] == "active"

    t = ev["type"]
    if t == "add":
        if ev["grant"] not in grants and active(ev["owner"]):
            grants[ev["grant"]] = {
                "owner": ev["owner"],
                "viewer": ev["viewer"],
                "revoked": False,
                "generation": accounts[ev["owner"]]["generation"],
                "categories": [],
            }
    elif t == "setCategories":
        grant = grants.get(ev["grant"])
        if grant is not None and live(s, grant):
            grant["categories"] = list(ev["categories"])
    elif t == "remove":
        grant = grants.get(ev["grant"])
        if grant is not None and active(grant["owner"]):
            grant["revoked"] = True
    elif t == "stopAll":
        if active(ev["owner"]):
            accounts[ev["owner"]]["generation"] += 1
    elif t == "deleteAccount":
        accounts[ev["account"]]["status"] = "deleting"
    return s


def normalised(state: dict) -> str:
    s = copy.deepcopy(state)
    for grant in s["grants"].values():
        grant["categories"] = sorted(grant["categories"])
    return key(s)


def check_category_order(where: str, categories: list[str]) -> None:
    if categories != sorted(categories, key=CATEGORY_ORDER.index):
        fail(where, f"categories {categories} are not in the canonical order")


def check_grant_ledger(name: str, doc: dict) -> None:
    if doc["constants"]["categories"] != CATEGORY_ORDER:
        fail(name, "constants.categories must list the seven categories in the canonical order")
    for sc in doc["scenarios"]:
        where = f"{name} scenario {sc['id']}"
        state = sc["initial"]
        known = set(state["accounts"])
        for n, step in enumerate(sc["steps"]):
            ev = step["event"]
            for field in ("owner", "viewer", "account"):
                if field in ev and ev[field] not in known:
                    fail(where, f"step {n}: unknown account {ev[field]}")
            if "categories" in ev:
                check_category_order(f"{where} step {n} event", ev["categories"])
            model = ledger_apply(state, ev)
            exp = step["expect"]
            for gid, grant in exp["state"]["grants"].items():
                check_category_order(f"{where} step {n} grant {gid}", grant["categories"])
            if normalised(model) != normalised(exp["state"]):
                fail(where, f"step {n}: reference model state differs from the expected state")
            for read in exp.get("reads", []):
                ok = can_read(model, read["viewer"], read["grant"])
                cats = model["grants"][read["grant"]]["categories"] if ok else []
                if ok != read["canRead"] or sorted(cats) != sorted(read["categories"]):
                    fail(where, f"step {n}: read {key(read)} but the model gives canRead={ok} categories={cats}")
            for write in exp.get("writes", []):
                grant = model["grants"].get(write["grant"])
                if grant is None:
                    fail(where, f"step {n}: write check on unknown grant {write['grant']}")
                    continue
                if not live(model, grant):
                    fail(where, f"step {n}: write checks are only asserted on live grants")
                if (write["account"] == grant["owner"]) != write["allowed"]:
                    fail(where, f"step {n}: write {key(write)} disagrees with canWriteSnapshot")
            state = exp["state"]


# ---------------------------------------------------------------- delete saga

SAGA_STATES = [
    {"phase": "intact", "hasAccount": True},
    {"phase": "intact", "hasAccount": False},
    {"phase": "localErased", "hasAccount": True},
    {"phase": "localErased", "hasAccount": False},
    {"phase": "awaitingServer", "hasAccount": True},
    {"phase": "erased", "hasAccount": True},
    {"phase": "erased", "hasAccount": False},
]
SAGA_EVENTS = ["confirm", "localCleanupFailed", "localCleanupDone", "serverFailed", "serverConfirmed", "relaunch"]


def expected_outputs(state: dict) -> dict:
    phase, has_account = state["phase"], state["hasAccount"]
    return {
        "dataVisible": phase == "intact",
        "dbKeyExists": phase == "intact",
        "identityKeyExists": has_account and phase != "erased",
        "intentExists": phase in ("localErased", "awaitingServer"),
    }


def check_server_seed(where: str, seed: dict) -> None:
    """The service replay reaches the seed through the API, so it must be consistent."""
    accounts = seed["accounts"]
    for gid, grant in seed["grants"].items():
        if grant["owner"] not in accounts or grant["viewer"] not in accounts:
            fail(where, f"seed grant {gid} names an unknown account")
        elif grant["owner"] == grant["viewer"]:
            fail(where, f"seed grant {gid} has the same owner and viewer")
        elif grant["generation"] > accounts[grant["owner"]]["generation"]:
            fail(where, f"seed grant {gid} is newer than its owner's generation")
    for iid, invite in seed["invites"].items():
        kind = invite["state"]["kind"]
        if invite["owner"] not in accounts:
            fail(where, f"seed invite {iid} names an unknown owner")
        if kind not in ("pending", "bound", "dead"):
            fail(where, f"seed invite {iid} is {kind}; an active invite comes with its grant")
        recipient = invite.get("recipient")
        if recipient is not None and (kind != "bound" or recipient not in accounts or recipient == invite["owner"]):
            fail(where, f"seed invite {iid}: a recipient is a known account other than the owner, on a bound invite")


def check_delete_saga(name: str, doc: dict) -> None:
    rows: dict[tuple, dict] = {}
    for i, row in enumerate(doc["table"]["rows"]):
        k = (key(row["from"]), row["event"]["type"])
        if k in rows:
            fail(name, f"table row {i} duplicates an earlier row")
        rows[k] = row
    reachable = {key(s) for s in SAGA_STATES}
    for s in SAGA_STATES:
        for e in SAGA_EVENTS:
            if (key(s), e) not in rows:
                fail(name, f"table has no row for {key(s)} + {e}")
    for (frm, e), row in rows.items():
        where = f"{name} table {frm} + {e}"
        if frm not in reachable or key(row["to"]) not in reachable:
            fail(where, "uses a state that cannot occur")
        if row["from"]["hasAccount"] != row["to"]["hasAccount"]:
            fail(where, "hasAccount never changes")
        if row["from"]["phase"] == "intact" and row["to"]["phase"] != "intact" and e != "confirm":
            fail(where, "only confirm leaves intact")
        if row["from"]["phase"] != "intact" and row["to"]["phase"] == "intact":
            fail(where, "intact is never re-entered")
        if row["from"]["phase"] == "erased" and row["to"]["phase"] != "erased":
            fail(where, "erased is absorbing")
        if (
            row["to"]["phase"] == "erased"
            and row["from"]["phase"] != "erased"
            and row["from"]["hasAccount"]
            and not (row["from"]["phase"] == "awaitingServer" and e == "serverConfirmed")
        ):
            fail(where, "with an account, erased needs the server confirmation")

    # Every state can still reach erased (the saga always finishes when failures stop).
    for s in SAGA_STATES:
        seen, frontier = {key(s)}, [key(s)]
        while frontier:
            current = frontier.pop()
            for e in SAGA_EVENTS:
                row = rows.get((current, e))
                if row and key(row["to"]) not in seen:
                    seen.add(key(row["to"]))
                    frontier.append(key(row["to"]))
        if not any(json.loads(k)["phase"] == "erased" for k in seen):
            fail(name, f"erased is not reachable from {key(s)}")

    outputs = {key(o["state"]): o["outputs"] for o in doc["stateOutputs"]}
    for s in SAGA_STATES:
        if key(s) not in outputs:
            fail(name, f"stateOutputs has no entry for {key(s)}")
        elif outputs[key(s)] != expected_outputs(s):
            fail(name, f"stateOutputs for {key(s)} break the design rules")

    for sc in doc["scenarios"]:
        where = f"{name} scenario {sc['id']}"
        state = sc["initial"]["saga"]
        seed = sc["initial"].get("server")
        if seed is not None:
            check_server_seed(where, seed)
        server_status, purged = "active", False
        for n, step in enumerate(sc["steps"]):
            e = step["event"]["type"]
            row = rows.get((key(state), e))
            if row is None:
                fail(where, f"step {n}: no table row for {key(state)} + {e}")
                break
            exp = step["expect"]
            if key(row["to"]) != key(exp["state"]):
                fail(where, f"step {n}: table gives {key(row['to'])}, fixture expects {key(exp['state'])}")
            if exp["outputs"] != outputs.get(key(exp["state"])):
                fail(where, f"step {n}: outputs disagree with stateOutputs")
            state = exp["state"]

            server = step.get("server")
            if "service" in sc["appliesTo"] and e == "serverConfirmed" and not server:
                fail(where, f"step {n}: a service scenario needs a server block on serverConfirmed")
            if not server:
                continue
            if seed is None:
                fail(where, f"step {n}: server block without initial.server")
                continue
            request, sexp = server["request"], server["expect"]
            if request is None:
                if e == "serverConfirmed":
                    fail(where, f"step {n}: serverConfirmed needs a request that reached the service")
            else:
                if e not in ("serverFailed", "serverConfirmed"):
                    fail(where, f"step {n}: a DELETE /account call must map to serverFailed or serverConfirmed")
                fault = server["fault"]
                if fault == "failBeforeAnyWrite":
                    response = "error"
                elif fault == "failMidPurge":
                    server_status, response = "deleting", "error"
                elif fault == "dropResponse":
                    server_status, purged, response = "deleting", True, "noResponse"
                else:
                    server_status, purged, response = "deleting", True, "ok"
                if sexp.get("response") != response:
                    fail(where, f"step {n}: response {sexp.get('response')} but the model gives {response}")
                if (e == "serverConfirmed") != (response == "ok"):
                    fail(where, f"step {n}: serverConfirmed must pair with an ok response, serverFailed with any other")
            if sexp["purgeComplete"] != purged:
                fail(where, f"step {n}: purgeComplete should be {purged}")
            if "accountStatus" in sexp:
                if purged:
                    fail(where, f"step {n}: accountStatus is unspecified after the purge completes")
                elif sexp["accountStatus"] != server_status:
                    fail(where, f"step {n}: accountStatus should be {server_status}")
            account = sc["context"]["account"]
            for read in sexp["reads"]:
                grant = seed["grants"].get(read["grant"])
                linked = grant is not None and account in (grant["owner"], grant["viewer"])
                if linked and grant["viewer"] == account and server_status == "deleting" and not purged:
                    fail(where, f"step {n}: read {key(read)} of a grant made to the account while its purge is incomplete is not modelled")
                ok = False
                if grant is not None and not (purged and linked):
                    owner = grant["owner"]
                    owner_status = server_status if owner == account else seed["accounts"][owner]["status"]
                    ok = (
                        grant["viewer"] == read["viewer"]
                        and not grant["revoked"]
                        and grant["generation"] == seed["accounts"][owner]["generation"]
                        and owner_status == "active"
                    )
                if ok != read["canRead"]:
                    fail(where, f"step {n}: read {key(read)} but the model gives canRead={ok}")


# ---------------------------------------------------------------- main

CHECKS = {"invite": check_invite, "grantLedger": check_grant_ledger, "deleteSaga": check_delete_saga}


def main() -> int:
    docs = load_all()
    validate_schema(docs)
    seen_ids: dict[str, str] = {}
    machines = set()
    for name, doc in docs.items():
        if name == SCHEMA_NAME:
            continue
        machine = doc.get("machine")
        if machine not in CHECKS:
            fail(name, f"unknown machine {machine!r}")
            continue
        machines.add(machine)
        for sc in doc.get("scenarios", []):
            if sc["id"] in seen_ids:
                fail(name, f"scenario id {sc['id']} also used in {seen_ids[sc['id']]}")
            seen_ids[sc["id"]] = name
        try:
            CHECKS[machine](name, doc)
        except (KeyError, TypeError, ValueError) as exc:
            fail(name, f"malformed fixture ({type(exc).__name__}: {exc})")
    for machine in CHECKS:
        if machine not in machines:
            fail("folder", f"no fixture file for machine {machine}")

    if errors:
        for line in errors:
            print(f"FAIL {line}")
        print(f"{len(errors)} problem(s) in {len(docs)} file(s)")
        return 1
    scenario_count = len(seen_ids)
    print(f"OK: {len(docs)} JSON files parse; {scenario_count} scenarios agree with the tables and the reference model")
    return 0


if __name__ == "__main__":
    sys.exit(main())
