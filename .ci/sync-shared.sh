#!/usr/bin/env bash
# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0
#
# Pull the shared Calvana tier into this repository. Run from the repository root.
#   .ci/sync-shared.sh /path/to/standards
#
# Files listed here are owned by the standards repo and overwritten wholesale. The marked
# block in AGENTS.md is replaced in place, leaving package-specific sections untouched.
set -euo pipefail

STANDARDS="${1:?usage: sync-shared.sh /path/to/standards}"
[ -d "$STANDARDS/shared" ] || { echo "not a standards checkout: $STANDARDS"; exit 1; }

SRC="$STANDARDS/shared"

for f in NOTICE .JuliaFormatter.toml .ci/check-headers.sh .ci/link-skills.sh; do
    mkdir -p "$(dirname "$f")"
    cp "$SRC/$f" "$f"
    echo "synced $f"
done
chmod +x .ci/check-headers.sh .ci/link-skills.sh

rm -rf .agents/skills
mkdir -p .agents
cp -r "$SRC/.agents/skills" .agents/skills
echo "synced .agents/skills/"

python3 - "$SRC/AGENTS.shared.md" AGENTS.md <<'PY'
import sys

block_path, agents_path = sys.argv[1], sys.argv[2]
block = open(block_path).read().strip("\n")
text = open(agents_path).read()

BEGIN = "<!-- CALVANA:SHARED:BEGIN"
END = "<!-- CALVANA:SHARED:END -->"

start = text.find(BEGIN)
end = text.find(END)
if start == -1 or end == -1:
    sys.exit("AGENTS.md has no CALVANA:SHARED block — add one before syncing")

updated = text[:start] + block + text[end + len(END):]
if updated != text:
    open(agents_path, "w").write(updated)
    print("updated AGENTS.md shared block")
else:
    print("AGENTS.md shared block already current")
PY

.ci/link-skills.sh
echo "done"