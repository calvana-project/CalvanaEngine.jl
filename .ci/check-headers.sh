#!/usr/bin/env bash
# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0
#
# Fail if any TRACKED Julia source file is missing its SPDX header.
# Invoked by the package's CI lint job. Run it from anywhere inside a package checkout.
#
# Enumeration is `git ls-files`, not `find src test`. That matters three ways, all of them
# bugs this replaced (2026-09-07, see the architecture repo's
# ai-docs/architecture-review-2026-09-07.md §A9):
#   - `find src test` silently missed every .jl outside those two directories — docs/make.jl
#     in every PkgTemplates package, and ext/ where package extensions live.
#   - `find`'s errors were sent to /dev/null, so running from the wrong directory found zero
#     files and reported "all Julia sources carry an SPDX header" with exit 0. A check that
#     cannot fail is worse than no check, because CI is trusted.
#   - the comment said "tracked" while `find` walked the filesystem, so an untracked scratch
#     file under src/ failed CI despite not being part of the package.
set -euo pipefail

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
    echo "check-headers.sh: not inside a git work tree — cannot enumerate tracked files" >&2
    exit 2
}
cd "$(git rev-parse --show-toplevel)"

[ -f Project.toml ] || {
    echo "check-headers.sh: no Project.toml at $(pwd) — this is a package CI check, run it" >&2
    echo "  from inside a Calvana package checkout (e.g. packages/CalvanaEngine)." >&2
    exit 2
}

mapfile -d '' -t files < <(git ls-files -z '*.jl')
if [ "${#files[@]}" -eq 0 ]; then
    echo "check-headers.sh: no tracked .jl files — refusing to report success" >&2
    exit 2
fi

fail=0
for file in "${files[@]}"; do
    if ! head -n 3 "$file" | grep -q '^# SPDX-License-Identifier: Apache-2.0$'; then
        echo "missing SPDX identifier: $file"
        fail=1
    fi
    if ! head -n 3 "$file" | grep -q '^# Copyright (c) '; then
        echo "missing copyright line: $file"
        fail=1
    fi
done

if [ "$fail" -eq 0 ]; then
    echo "all ${#files[@]} tracked Julia sources carry an SPDX header"
fi
exit "$fail"
