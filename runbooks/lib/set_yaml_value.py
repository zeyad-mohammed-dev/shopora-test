#!/usr/bin/env python3
"""Set `key: "value"` inside a top-level block of a simple YAML file, keeping comments.

Usage: set_yaml_value.py FILE BLOCK KEY VALUE
  e.g. set_yaml_value.py values-dev.yaml image tag abc1234
Used by gitops-rollback.sh and set-public-url.sh when `yq` is not installed.
"""
import re
import sys

path, block, key, value = sys.argv[1:5]
lines = open(path, encoding="utf-8").read().split("\n")
in_block = False
done = False
for i, line in enumerate(lines):
    if not line.strip() or line.lstrip().startswith("#"):
        continue
    if re.match(r"^\S", line):
        in_block = line.rstrip() == block + ":"
    elif in_block and re.match(r"^\s+" + re.escape(key) + r":", line):
        indent = re.match(r"^(\s+)", line).group(1)
        lines[i] = '%s%s: "%s"' % (indent, key, value)
        done = True
        break
if not done:
    sys.exit("could not find %s.%s in %s" % (block, key, path))
open(path, "w", encoding="utf-8").write("\n".join(lines))
