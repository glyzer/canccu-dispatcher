<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
Closes #7
Package: -
Risk: low — a small change to one command
Tier: fix
Decisions made:
- the limit is checked in `bin/tally` with the other checks of the count, before the store is touched.
- leading zeros are allowed, as before; the limit is on the value, and the count is read in decimal (`010` adds 10, not 8).
Next action: review
Verification run: bash tests/store.sh — all ok
Testing: `tests/store.sh` "a count over 1000000 is refused" (fails before: the count was added); "… in decimal" (fails before: `010` added 8); "a count with leading zeros is added" (`00000005` adds 5).
Revert: plain revert
