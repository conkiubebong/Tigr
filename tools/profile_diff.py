#!/usr/bin/env python3
"""daomai profile --diff : offline analyzer for the Tigr Resource Inspector
callstack snapshots (docs/development/design/resource-inspector-callstack-2026-12-15.md,
section 6b).

This is the low-risk, non-compiler-core piece of that design: it does not
touch win_gc.tg or the front end and can be built/tested entirely against
fixture files before the runtime side (WIN_CALL_SHADOW/WIN_CALL_TABLE) exists.

Input formats (see the design doc for the authoritative spec; this first cut
accepts JSON snapshots as a stand-in for the eventual raw `.bss` dump the
sampler will produce -- the *shape* of the data, not the exact on-disk byte
layout, is what this tool depends on, and that shape is what the design doc
fixes):

  <program>.tigrsym   -- CSV-like text, one line per frame_id:
      # function_id,file,line,name
      1,app/main.tg,12,main
      ...

  <snapshot>.json     -- one JSON object:
      {
        "alloc_seq": 12345,
        "slots": [
          {"stack_hash": 2882400018, "frame_ids": [3,2,1],
           "outstanding_count": 120, "outstanding_bytes": 184320,
           "total_allocs": 400, "total_frees": 280,
           "first_seen_seq": 10, "last_seen_seq": 12300},
          ...
        ]
      }

Usage:
  profile_diff.py --sym program.tigrsym --full after.json [--top 20]
  profile_diff.py --sym program.tigrsym --diff before.json after.json [--top 20]
"""
import argparse
import json
import sys
from pathlib import Path


def load_sym(path):
    """Parse a .tigrsym file into {frame_id: (file, line, name)}."""
    frames = {}
    with open(path, "r", encoding="utf-8-sig") as f:
        for lineno, raw in enumerate(f, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split(",", 3)
            if len(parts) != 4:
                raise ValueError(f"{path}:{lineno}: expected 4 fields, got {len(parts)!r}: {line!r}")
            fid_s, file_, lno_s, name = parts
            try:
                fid = int(fid_s)
                lno = int(lno_s)
            except ValueError as e:
                raise ValueError(f"{path}:{lineno}: bad function_id/line: {line!r}") from e
            frames[fid] = (file_, lno, name)
    return frames


def load_snapshot(path):
    """Parse a snapshot JSON file into {stack_hash: slot_dict}."""
    with open(path, "r", encoding="utf-8-sig") as f:
        data = json.load(f)
    slots = {}
    for slot in data.get("slots", []):
        slots[slot["stack_hash"]] = slot
    return data.get("alloc_seq", 0), slots


def format_stack(frame_ids, frames):
    lines = []
    for fid in frame_ids:
        if fid == 0:
            break  # sentinel: stack bottom, fewer than 8 real frames
        if fid in frames:
            file_, lno, name = frames[fid]
            lines.append(f"    {file_}:{lno} {name}")
        else:
            lines.append(f"    <unknown frame_id {fid}>")
    return lines


def print_ranked(rows, frames, top):
    rows.sort(key=lambda r: r["sort_key"], reverse=True)
    for row in rows[:top]:
        slot = row["slot"]
        if "delta_bytes" in row:
            header = (
                f"{row['delta_bytes']:+d} bytes, {row['delta_count']:+d} allocs"
                f"  (now {slot['outstanding_bytes']} bytes / {slot['outstanding_count']} allocs)  stack:"
            )
        else:
            header = (
                f"{slot['outstanding_bytes']} bytes, {slot['outstanding_count']} allocs  stack:"
            )
        print(header)
        for line in format_stack(slot["frame_ids"], frames):
            print(line)
        print()


def cmd_full(args):
    frames = load_sym(args.sym)
    _, slots = load_snapshot(args.full)
    rows = [{"slot": s, "sort_key": s["outstanding_bytes"]} for s in slots.values()]
    print_ranked(rows, frames, args.top)


def cmd_diff(args):
    frames = load_sym(args.sym)
    _, before = load_snapshot(args.diff[0])
    _, after = load_snapshot(args.diff[1])
    rows = []
    for stack_hash, slot in after.items():
        before_slot = before.get(stack_hash)
        before_bytes = before_slot["outstanding_bytes"] if before_slot else 0
        before_count = before_slot["outstanding_count"] if before_slot else 0
        delta_bytes = slot["outstanding_bytes"] - before_bytes
        delta_count = slot["outstanding_count"] - before_count
        rows.append({
            "slot": slot,
            "delta_bytes": delta_bytes,
            "delta_count": delta_count,
            "sort_key": delta_bytes,
        })
    print_ranked(rows, frames, args.top)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--sym", required=True, help="path to <program>.tigrsym")
    p.add_argument("--top", type=int, default=20, help="how many stacks to print (default 20)")
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--full", metavar="SNAPSHOT.json", help="rank one snapshot by outstanding bytes")
    g.add_argument("--diff", nargs=2, metavar=("BEFORE.json", "AFTER.json"), help="rank growth between two snapshots")
    args = p.parse_args(argv)

    if not Path(args.sym).exists():
        print(f"error: symbol file not found: {args.sym}", file=sys.stderr)
        return 1

    if args.full:
        if not Path(args.full).exists():
            print(f"error: snapshot not found: {args.full}", file=sys.stderr)
            return 1
        cmd_full(args)
    else:
        for path in args.diff:
            if not Path(path).exists():
                print(f"error: snapshot not found: {path}", file=sys.stderr)
                return 1
        cmd_diff(args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
