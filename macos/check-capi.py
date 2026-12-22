#!/usr/bin/env python3
"""Checks that each engine function the Mac app calls takes as many arguments in Zig as include/ghostty.h says.

A mismatch compiles and links, then reads the wrong registers at run time: ghostty_surface_free_text took
only the text, so it was handed the surface and freed nothing, and Wex leaked every text it read.
Exit status 1 lists each mismatch.
"""
import glob
import re
import sys


def count(args):
    args = re.sub(r"\s+", " ", args).strip().rstrip(",")
    if args in ("", "void"):
        return 0
    depth, n = 0, 1
    for c in args:
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            n += 1
    return n


def main():
    header = open("include/ghostty.h").read()
    header = re.sub(r"//.*", "", re.sub(r"/\*.*?\*/", "", header, flags=re.S))
    declared = {m[1]: count(m[2]) for m in re.finditer(r"\b(ghostty_\w+)\s*\(([^;{]*?)\)\s*;", header, re.S)}
    wrong = []
    for path in glob.glob("src/**/*.zig", recursive=True):
        for m in re.finditer(r"export fn (ghostty_\w+)\s*\((.*?)\)\s*[^{;]*\{", open(path).read(), re.S):
            name, n = m[1], count(m[2])
            if name in declared and declared[name] != n:
                wrong.append(f"{name}: ghostty.h has {declared[name]} arguments, {path} has {n}")
    for line in wrong:
        print("error: " + line)
    sys.exit(1 if wrong else 0)


if __name__ == "__main__":
    main()
