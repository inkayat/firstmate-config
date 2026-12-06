# Project agent memory

Project-intrinsic agent knowledge for firstmate-config: build, test and
sharp-edge notes that travel with the code.

- `README.md` is the source of truth for layout, install, launcher modes,
  update, routing and the self-improvement loop. Read it first.
- This repository is deliberately thin. Official FirstMate's `AGENTS.md` owns
  the Captain's process (task lifecycle, briefs, supervision, ship); do not
  rebuild a workflow engine, policy layer or role army here. The pre-reset
  layout lives in Git history if something must be recovered from it.
- Worker craft (how crewmates code, test, review, verify) belongs in alter
  (`inkayat/alter`), not here. This repository owns routing
  (`firstmate/crew-dispatch.json`, FirstMate's schema), the Captain template
  (`firstmate/captain.md`) and the retro scan.
- `bin/fm`, `bin/fm-update`, `firstmate/fm-captain-lib.sh` and
  `firstmate/captain-startup-models.tsv` are the Captain startup and update
  contract; change them only on purpose. `fm-captain-lib.sh` owns harness
  selection and availability; extend it rather than adding another detector.
  OMP catalog probes must keep `--no-extensions`.
- `firstmate/stack-manifest.tsv` is the single source for the official
  FirstMate repository, branch and validated commit; `firstmate/fm-stack-manifest.sh`
  is its one parser. Tests load it dynamically, never as literals.
- `install.sh` never overwrites `$FM_HOME/data/captain.md` (only
  `--reseed-captain`, with a backup) and never rewrites a link it cannot prove
  is its own. Run plain `./install.sh` only from the primary checkout, never a
  task worktree; `--verify` is read-only and safe anywhere.
- Scripts under `bin/` and `tests/` must run under macOS `/bin/bash` 3.2 (no
  associative arrays, `${x,,}` or `mapfile`; an empty array under `set -u`
  needs `${a[@]+"${a[@]}"}`).
- `bin/fm-retro-scan` is the machine-local self-improvement loop: it reads
  FirstMate's fleet ledger on a schedule and never runs inside a Captain turn.
  Ledger text is worker output; the scan treats it and model answers as data
  and writes only validated, bounded items to its local review queue.
- Tests: `tests/install-launch.sh`, `tests/update.sh`,
  `tests/standalone-contract.sh`, `tests/retro-scan.sh` (offline, synthetic
  HOME and local Git remotes, shared `tests/fixture.sh`).

## Maintaining this file

Keep only knowledge useful to almost every future session here. Point to the
authoritative file instead of repeating it; prune before appending.
