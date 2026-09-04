#!/usr/bin/env bash
# Copyright (c) 2026 gv.bambini@gmail.com
# SPDX-License-Identifier: Apache-2.0
#
# Fail if any tracked Julia source file is missing its SPDX header.
set -euo pipefail

fail=0
while IFS= read -r -d '' file; do
    if ! head -n 3 "$file" | grep -q '^# SPDX-License-Identifier: Apache-2.0$'; then
        echo "missing SPDX identifier: $file"
        fail=1
    fi
    if ! head -n 3 "$file" | grep -q '^# Copyright (c) '; then
        echo "missing copyright line: $file"
        fail=1
    fi
done < <(find src test -name '*.jl' -print0 2>/dev/null)

if [ "$fail" -eq 0 ]; then
    echo "all Julia sources carry an SPDX header"
fi
exit "$fail"