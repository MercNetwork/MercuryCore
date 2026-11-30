#!/usr/bin/env python3
"""Apply image/plasma-packages.txt to plasma-core-desktop's snapcraft.yaml.

Edits the plasma-debs part's stage-packages list line by line, so the
rest of the file (comments, block scalars) is left exactly as upstream
wrote it. Fails loudly if the file no longer looks the way we expect.
"""
import re
import sys

yaml_path, changes_path = sys.argv[1], sys.argv[2]

add, remove = [], []
for raw in open(changes_path, encoding="utf-8"):
    line = raw.split("#", 1)[0].strip()
    if not line:
        continue
    if line[0] == "+":
        add.append(line[1:].strip())
    elif line[0] == "-":
        remove.append(line[1:].strip())
    else:
        sys.exit(f"patch-plasma: bad line (needs + or -): {raw.rstrip()}")

lines = open(yaml_path, encoding="utf-8").read().split("\n")

# Find `  plasma-debs:` then its `    stage-packages:` key.
try:
    part = next(i for i, l in enumerate(lines) if l.rstrip() == "  plasma-debs:")
    header = next(i for i in range(part + 1, len(lines)) if lines[i].rstrip() == "    stage-packages:")
except StopIteration:
    sys.exit("patch-plasma: plasma-debs/stage-packages not found; upstream layout changed")

item = re.compile(r"^      - ([A-Za-z0-9.+:-]+)\s*(#.*)?$")
end = header + 1
present = []
while end < len(lines):
    l = lines[end]
    m = item.match(l)
    if m:
        present.append(m.group(1))
    elif l.strip() and not l.lstrip().startswith("#"):
        break
    end += 1

missing = [p for p in remove if p not in present]
if missing:
    sys.exit(f"patch-plasma: not in upstream's list (already gone?): {' '.join(missing)}")

block = [l for l in lines[header + 1:end]
         if not (item.match(l) and item.match(l).group(1) in remove)]
block = [f"      - {p}" for p in add if p not in present] + block
lines[header + 1:end] = block

open(yaml_path, "w", encoding="utf-8").write("\n".join(lines))
print(f"patch-plasma: +{' +'.join(add) if add else ''} -{' -'.join(remove) if remove else ''}")
