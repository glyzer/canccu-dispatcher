<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
# Upgrading

An upgrade installs a new release beside the old one and switches `current` to it
([`install.md`](install.md)). It never touches `~/.canccu`. A running dispatcher, and every run it
started, keeps the release it started from until it is restarted, so an upgrade is safe at any
time; the sequence below makes the switch clean, with no project running two releases at once.

## The sequence

For each project (`--project <p>`; the examples use the project `web`):

1. **Pause**: `canccu-pause --project web`. No new run starts, a review, fix or resume of work
   in flight included; running runs go on.
2. **Stop** the dispatcher: in its window `dispatch`, press Ctrl-C while the pane is quiet,
   between passes (a pass that is reaping or starting runs is busy; wait for its log lines to
   end). A paused dispatcher still reaps and merges what passed; a stopped one does
   nothing. The runs keep going in their own windows.
3. **Wait** until no run is left: `canccu-status --project web` lists none under running, and the
   monitor's NOW is empty. A run that must not wait can be stopped with `canccu-stop <n>`
   (`canccu-run <n>` continues it later).
4. **Install** the new release, from its tarball or checkout: `./install.sh` (with the same
   `--prefix` as before, if you gave one). It names any process still on an older release.
5. **Restart** the dispatcher in its window: `canccu-dispatch --project web`. Its first pass reaps
   the runs that finished while it was stopped. The monitor in the right pane picks up the new
   release when you restart it too (Ctrl-C, then `canccu-monitor --project web`).
6. **Resume**: `canccu-resume --project web`.

Then check: `canccu-dispatcher --version`, and `canccu-dispatcher doctor` prints `no problems
found` (it names a process left on an older release).

## The old labels

From this release the dispatcher uses four labels, `ready`, `needs-you`, `accepted` and
`security`; the rest are its state or body lines ([`reference/labels.md`](reference/labels.md#labels)).
The old ones (`in-progress`,
`awaiting-accept`, `follow-up`, `dispatcher-claim`, `plan-ok`, `checkpoint-ok`, `manual-accept`,
`needs-work`, `checkpoint`, `epic`, `blocked`, `fast`) are still read for one release. Upgrade every host before you migrate: an older
dispatcher still reads the old labels, and finds the dispatcher claim by its label.

1. Stop the project's dispatcher loop (step 2 above).
2. `canccu-dispatcher migrate-labels --dry-run --project web` prints each change;
   without `--dry-run` it makes them. Keep that list: a downgrade after it needs the old labels
   added back by hand. What only you can say again (`plan-ok`, `checkpoint-ok`, `needs-work`) is
   listed and kept, and label definitions are never deleted.
3. `canccu-init --check` lists any open item that still carries one.
4. Copy the files from `templates/` into your repo and your leader's directory again.

## Between passes

A dispatcher loop started from an install (not from a checkout) compares its own release with
`current` before each pass. Once an install switched `current`, it logs "upgrade to <version>
pending", and `canccu-status`, the monitor and the snapshot (`pass.upgrade`) show it.

- With `UPGRADE=auto` (the default) nothing new starts, as under a pause. Runs in flight go on.
  Once no run of the project is live, the loop runs the new release's `canccu-dispatch` in its own
  place: the same pane, the same project, the same lock and claim. So an install alone upgrades a
  running dispatcher; the sequence above is for an upgrade you want to time yourself.
- With `UPGRADE=manual` the loop only logs and shows the pending upgrade, and goes on with its own
  release until you restart it.

The monitor is not restarted: restart it by hand as in step 5.

## 1.1 → 1.2

**Removed keys.** A line that sets one of these has no effect. `canccu-dispatcher doctor` names the
file and the key (a warning: its exit code does not change), and the dispatcher logs the same line
once per key. Delete the line.

- `CONTEXT_PACK_MODEL`, `BUDGET_PACK`: the context pack before a package's first build is gone
  (#567). A `.canccu/` line in a clone's `info/exclude` may stay.
- `REVIEW_BRAKE`: the review brake is a manual switch (#571): `canccu-dispatcher brake on` engages
  it. A brake that is on stays on until `brake release`.

**Changed defaults.**

- Intake no longer runs by itself: set `INTAKE=on` to keep it.
- The digest is off by default: set `DIGEST=on` to keep it.

## Before you upgrade

- Read the release's `CHANGELOG.md` entry. A new config key gets its default by itself, as long
  as your `~/.canccu/config` leaves it commented out ([`reference/config.md`](reference/config.md)).
- A new rules key is not added to an existing project's `rules` file: copy the line from
  `profiles/default/rules` when you want to change it.
- A host profile (`HOST_PROFILE`) pins the plan-dependent values, so a changed default does not
  move them.
- A changed default moves every project that does not set the key. The release's CHANGELOG entry
  names each one and the line that keeps the old value: put it in the project's `config` (or, for
  a rules key, its `rules`) before you restart.

## Going back

`canccu-dispatcher rollback` points `current` at the previous release; run the same sequence
around it. The last three releases are kept, and a release a live dispatcher or run uses is never
pruned.

A release older than the state format stops with "state format <n> is newer than this release
knows" (0.1.4 after 0.2.0: format 3; 0.2.0 after 0.3.0: format 4; 0.3.0 after 0.4.0: format 5).
Going back from 5 to 4, 3 or 2 is safe by hand, as migrations 3 and 4 change no field and 5 only
marks finished steps: stop the dispatcher, write the older release's format (`4` for 0.3.0, `3`
for 0.2.0, `2` for 0.1.4) to the project's `state.format`
([`reference/state.md`](reference/state.md)), then roll back. Releases before 0.1.3 have no
format check: they read any state as it is.
