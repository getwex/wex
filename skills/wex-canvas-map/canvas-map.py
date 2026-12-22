#!/usr/bin/env python3
"""Prints where the other terminals sit on the Wex canvas, seen from this terminal's card.

This terminal's tmux session carries @lostty_surface, the id of its pane on the canvas. Wex saves every card's
frame (y grows downward) in last-session-<bundle id>.json every few seconds. The map lists the other cards in the
same zone by side (above, below, left, right) and distance, each with its Claude session name (the pane title) and
tmux session, the address +peers and ListAgents use. Read-only.
"""
import base64
import glob
import json
import os
import subprocess
import sys

def tmux(*args):
    try:
        return subprocess.run(["tmux", "-L", "lostty", *args], capture_output=True, text=True, timeout=3).stdout
    except Exception:
        return ""


def my_surface():
    pane = os.environ.get("TMUX_PANE")
    if not pane:
        return None
    out = tmux("display", "-p", "-t", pane, "#{@lostty_surface}").strip()
    return out or None


def surfaces_to_sessions():
    names = {}
    for line in tmux("list-sessions", "-F", "#{session_name}\t#{@lostty_surface}").splitlines():
        name, _, surface = line.partition("\t")
        if surface:
            names[surface] = name
    return names


def views(node):
    if isinstance(node, dict):
        if "view" in node:
            yield node["view"]
        for v in node.values():
            if isinstance(v, (dict, list)):
                yield from views(v)
    elif isinstance(node, list):
        for x in node:
            yield from views(x)


def load_canvas(surface):
    """The saved canvas that holds this surface: (cards, zones)."""
    folder = os.path.expanduser("~/Library/Application Support/Wex")
    files = sorted(glob.glob(os.path.join(folder, "last-session-*.json")), key=os.path.getmtime, reverse=True)
    for path in files:
        try:
            groups = json.load(open(path))["windows"]["groups"]
        except Exception:
            continue
        for group in groups:
            try:
                saved = json.loads(base64.b64decode(group["canvas"]["state"]))["saved"]
            except Exception:
                continue
            cards = []
            for c in saved.get("cards", []):
                (x, y), (w, h) = c["frame"]
                cards.append({"x": x, "y": y, "w": w, "h": h, "views": list(views(c.get("tree", {})))})
            if any(v.get("uuid") == surface for c in cards for v in c["views"]):
                return cards, saved.get("zones", [])
    return None, None


def zone_of(card, zones):
    cx, cy = card["x"] + card["w"] / 2, card["y"] + card["h"] / 2
    for z in zones:
        (zx, zy), (zw, zh) = z["frame"]
        if zx <= cx <= zx + zw and zy <= cy <= zy + zh:
            return z.get("name")
    return None


def overlap(a0, a1, b0, b1):
    return min(a1, b1) - max(a0, b0)


def direction(me, c):
    """above / below / left / right, by the side the card is past; diagonal cards go by the larger gap."""
    gaps = {
        "above": me["y"] - (c["y"] + c["h"]),
        "below": c["y"] - (me["y"] + me["h"]),
        "left": me["x"] - (c["x"] + c["w"]),
        "right": c["x"] - (me["x"] + me["w"]),
    }
    side = max(gaps, key=gaps.get)
    if gaps[side] < -min(me["w"], me["h"]) / 2:
        return "overlapping", 0
    return side, max(gaps[side], 0)


def label(card, sessions):
    parts = []
    for v in card["views"]:
        title = (v.get("title") or "").lstrip("✳⠂⠐ ").strip()
        session = sessions.get(v.get("uuid"), "?")
        if title.startswith("/") or title.startswith("…") or title.endswith(".local") or not title:
            folder = os.path.basename((v.get("pwd") or "").rstrip("/"))
            title = f"shell in {folder}" if folder else "shell"
        parts.append(f"{title} [tmux {session}]")
    return " + ".join(parts)


def main():
    surface = my_surface()
    if not surface:
        sys.exit("Not a Wex terminal: no Wex tmux pane here.")
    cards, zones = load_canvas(surface)
    if not cards:
        sys.exit("This terminal's card isn't in Wex's saved layout yet. Wait a few seconds and run it again.")
    sessions = surfaces_to_sessions()
    me = next(c for c in cards if any(v.get("uuid") == surface for v in c["views"]))
    my_zone = zone_of(me, zones)
    rows = {"above": [], "below": [], "left": [], "right": [], "overlapping": []}
    for c in cards:
        if c is me or zone_of(c, zones) != my_zone:
            continue
        side, gap = direction(me, c)
        if side in ("above", "below"):
            lined = overlap(me["x"], me["x"] + me["w"], c["x"], c["x"] + c["w"]) > 0
        else:
            lined = overlap(me["y"], me["y"] + me["h"], c["y"], c["y"] + c["h"]) > 0
        # Order inside a side: nearest first, then reading order (left to right, top to bottom).
        rows[side].append((not lined, round(gap / 100), c["y"] if side in ("left", "right") else c["x"], c, lined))
    lines = [
        f"Canvas map (Wex saved layout, zone {my_zone or 'none'}). This terminal is the card "
        f"\"{label(me, sessions)}\". Cards in the same zone, nearest first, left to right:"
    ]
    for side in ("above", "below", "left", "right", "overlapping"):
        items = sorted(rows[side], key=lambda r: r[:3])
        for i, (_, _, _, c, lined) in enumerate(items, 1):
            where = "" if lined else " (offset, not straight " + side + ")"
            lines.append(f"- {side} {i}: {label(c, sessions)}{where}")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
