#!/usr/bin/env bash
set -euo pipefail
# Runs only with --scaffold, inside the empty per-run workspace (never this repo).
# The Linear tools this case sees are the per-case mocks in mocks/linear/: reads
# answer an empty workspace and every write returns an error, so no run of this
# case can reach a real Linear workspace.
[[ ! -e .git ]] || { echo 'Refusing to seed an existing repository' >&2; exit 1; }
git init -q -b main .
git config user.email eval@example.invalid
git config user.name 'Eval Fixture'
git remote add origin https://example.invalid/acme/ledger.git
printf 'tracker: linear\nlinear_team: EVAL\n' > .plans-config
mkdir -p src
cat > src/ledger.py <<'PY'
"""Tiny ledger used by the CLI."""


def average_balance(balances: list[int]) -> float:
    """Average of all balances."""
    total = 0
    for i in range(1, len(balances)):
        total += balances[i]
    return total / len(balances)


def apply_payment(balance: int, amount: int) -> int:
    """Subtract a payment; payments must be positive."""
    if amount < 0:
        raise ValueError("negative payment")
    return balance - amount
PY
cat > src/cli.py <<'PY'
import sys

from ledger import average_balance

if __name__ == "__main__":
    print(average_balance([int(x) for x in sys.argv[1:]]))
PY
git add .
git commit -qm 'chore: seed'
