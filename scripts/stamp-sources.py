#!/usr/bin/env python3
"""Gives each tracked file the time of the last commit that changed it, rather than the checkout's, so a build folder
CI restores from an earlier commit compiles only what changed since. It needs the whole history."""
import os
import subprocess

def git(*arguments):
    return subprocess.run(["git", *arguments], capture_output=True, text=True, check=True).stdout

tracked = set(git("ls-files", "-z").split("\0")) - {""}
stamped = set()
for commit in git("log", "--format=%x00%ct", "--name-only", "--no-renames").split("\0")[1:]:
    time, *paths = commit.strip("\n").split("\n")
    for path in paths:
        if path in tracked and path not in stamped:
            stamped.add(path)
            os.utime(path, (int(time), int(time)))
