#!/usr/bin/env bash
# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0
#
# Fail if any Julia source file that will reach the repo is missing its SPDX header.
# Invoked by the package's CI lint job. Run it from anywhere inside a package checkout.
#
# Enumeration is `git ls-files`, not `find src test`. That matters three ways, all of them
# bugs this replaced:
#   - `find src test` silently missed every .jl outside those two directories — docs/make.jl
#     in every PkgTemplates package, and ext/ where package extensions live.
#   - `find`'s errors were sent to /dev/null, so running from the wrong directory found zero
#     files and reported "all Julia sources carry an SPDX header" with exit 0. A check that
#     cannot fail is worse than no check, because CI is trusted.
#   - the comment said "tracked" while `find` walked the filesystem, so an untracked scratch
#     file under src/ failed CI despite not being part of the package.
#
# `--others --exclude-standard` adds files that are untracked but NOT gitignored — a new
# source that has been written and not yet staged. Without them the check is green locally
# and red in CI, because by the time CI sees the file it is committed: the one ordering in
# which a header check cannot help you. It does not reintroduce the scratch-file bug above,
# because `--exclude-standard` honours .gitignore where `find` ignored it, and a .jl that is
# neither tracked nor ignored is a file on its way into the repo. On a CI checkout every file
# is tracked, so this adds nothing there and costs nothing.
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

mapfile -d '' -t files < <(git ls-files -z --cached --others --exclude-standard '*.jl')
if [ "${#files[@]}" -eq 0 ]; then
    echo "check-headers.sh: no .jl files found — refusing to report success" >&2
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
    echo "all ${#files[@]} Julia sources carry an SPDX header (tracked and staged-to-be)"
fi
exit "$fail"
