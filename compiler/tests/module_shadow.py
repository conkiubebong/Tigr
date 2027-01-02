# SPDX-License-Identifier: MIT OR Apache-2.0
"""Test-only module invalidation predictor. No production build reads its output."""

import hashlib
import json
from pathlib import Path
import subprocess
import sys

COMPILER = Path(__file__).resolve().parents[1]
HOST = {"win32": "windows", "darwin": "macos", "linux": "linux"}[sys.platform]


def build_probe(driver, folder):
    output = folder / ("probe.exe" if HOST == "windows" else "probe")
    paths = [COMPILER, COMPILER / "native", COMPILER / "runtime", COMPILER / "modules/tigr_sha256"]
    subprocess.run([driver, "build", COMPILER / "tests/module_shadow_probe.tg",
                    *[arg for path in paths for arg in ("--path", path)], "--no-cache", "-o", output],
                   cwd=folder, check=True, timeout=300)
    return output


def collect(probe, folder, entry, paths):
    result = subprocess.run([probe, HOST, entry, *paths], cwd=folder, capture_output=True,
                            check=True, text=True, encoding="utf-8", timeout=45)
    context = [1, HOST, str(folder.resolve()), entry, paths, hashlib.sha256(probe.read_bytes()).hexdigest()]
    snapshot = dict(context=context, sources={}, runtime={}, absent=[], imports={}, exports={}, ok=False)
    for line in result.stdout.splitlines():
        kind, file, symbol, value = json.loads(line)
        if kind == "source":
            snapshot["sources"][file] = value
        elif kind == "runtime":
            snapshot["runtime"][file] = value
        elif kind == "absent":
            snapshot["absent"].append(file)
        elif kind == "import":
            snapshot["imports"].setdefault(file, []).append([symbol, value])
        elif kind in ("constant", "signature", "layout", "moves"):
            facts = snapshot["exports"].setdefault(file, {}).setdefault(symbol, {})
            facts.setdefault(kind, []).append(value)
        elif kind == "ownership":
            snapshot.setdefault("ownership", []).append(value)
        elif kind == "unsupported":
            snapshot["unsupported"] = True
        elif kind in ("ok", "error"):
            snapshot["ok"] = kind == "ok"
        else:
            raise ValueError(kind)
    for edges in snapshot["imports"].values():
        edges.sort()
    return snapshot


def predict(previous, current):
    files = current["sources"]
    if not previous or not previous["ok"] or not current["ok"]:
        return set(files), "cold-or-error"
    if previous.get("unsupported") or current.get("unsupported"):
        return set(files), "unsupported"
    if any(previous[key] != current[key] for key in ("context", "runtime", "absent")):
        return set(files), "resolution-or-context"

    # Rebuild edges from the new session even when both destinations have
    # identical signatures. Obsolete dependencies must stop affecting callers.
    dirty = {file for file, digest in files.items() if previous["sources"].get(file) != digest}
    for file, edges in current["imports"].items():
        if edges != previous["imports"].get(file):
            dirty.add(file)
        for target, symbol in edges:
            contract = current["exports"].get(target, {}).get(symbol)
            if not contract or len(contract.get("constant", [])) > 1:
                return set(files), "unknown-contract"
            if contract != previous["exports"].get(target, {}).get(symbol):
                dirty.add(file)

    # Class summaries omit methods. Always propagate a recheck through
    # class edges, even when the layout and ownership facts are unchanged.
    return propagate(current, dirty, classes_only=True), "observed"


def propagate(current, dirty, classes_only=False):
    # For code generation, assume every importer may embed the body until
    # actual reads by inlining and specialization are available.
    reverse = {}
    for caller, edges in current["imports"].items():
        for target, symbol in edges:
            if classes_only and "layout" not in current["exports"][target][symbol]:
                continue
            reverse.setdefault(target, set()).add(caller)
    affected = set(dirty)
    pending = list(dirty)
    while pending:
        for caller in reverse.get(pending.pop(), ()):
            if caller not in affected:
                pending.append(caller)
                affected.add(caller)
    return affected


def checksum(snapshot):
    return hashlib.sha256(json.dumps(snapshot, sort_keys=True).encode()).hexdigest()


def observe(probe, folder, entry, paths, state):
    current = collect(probe, folder, entry, paths)
    try:
        previous = json.loads(state.read_text())
        if previous.pop("checksum") != checksum(previous):
            previous = None
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        previous = None
    dirty, reason = predict(previous, current)
    current["checksum"] = checksum(current)
    state.write_text(json.dumps(current, sort_keys=True, indent=2))
    return dict(processed=sorted(current["sources"]), recheck=sorted(dirty),
                recode=sorted(propagate(current, dirty)), reason=reason)
