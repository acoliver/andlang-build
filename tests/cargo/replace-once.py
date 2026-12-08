"""replace-once.py FILE FROM TO: replace the one occurrence of FROM in FILE.

Leaves FILE unchanged, and says so, unless FROM occurs exactly once.
"""
import sys

path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path).read()
count = text.count(old)
if count != 1:
    print(f"replace-once: {old!r} occurs {count} times in {path}; nothing changed")
    sys.exit(1)
open(path, "w").write(text.replace(old, new))
