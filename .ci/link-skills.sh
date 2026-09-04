#!/usr/bin/env bash
# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0
#
# Canonical skills live in .agents/skills/ — tool-neutral, one copy, version controlled.
# Each agent looks somewhere different, so expose them by symlink rather than duplication.
# Run from the repository root. Re-run after adding a skill.
#
# Add a line per tool as you adopt it; only paths verified against a tool's own docs
# belong here.
set -euo pipefail

CANONICAL=".agents/skills"
TARGETS=(".claude/skills")   # Claude Code follows symlinks for skills

[ -d "$CANONICAL" ] || { echo "no $CANONICAL directory"; exit 1; }

for target in "${TARGETS[@]}"; do
    mkdir -p "$target"
    depth=$(awk -F/ '{print NF}' <<<"$target")
    prefix=$(printf '../%.0s' $(seq 1 "$depth"))
    for skill in "$CANONICAL"/*/; do
        name=$(basename "$skill")
        ln -sfn "${prefix}${CANONICAL}/${name}" "${target}/${name}"
        echo "linked ${target}/${name}"
    done
done