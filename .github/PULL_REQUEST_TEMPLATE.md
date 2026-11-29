## What this changes

<!-- One or two sentences. Link the issue if there is one. -->

## Does it touch protection?

<!-- Delete the lines that do not apply. -->

- [ ] No: UI, documentation, tooling or tests only.
- [ ] Yes, and it cannot make protection weaker, start later, end sooner or be removed faster than before.
- [ ] Yes, and it changes when a restriction is reduced. The strict-mode vectors in `tool/vectors/generate_vectors.py` were updated and the reasoning is explained below.

## Checks

- [ ] `tool/check.ps1` (Windows) or the equivalent commands in `docs/testing.md` pass locally, or CI is green.
- [ ] New rules have tests in **both** Swift and Dart, or a shared vector.
- [ ] No network access, analytics, accounts or new runtime dependencies were added (`tool/check/offline_guard.py`).
- [ ] No PIN, application token, schedule or other personal detail is written to a log.
- [ ] If behaviour on a real iPhone changed, `docs/acceptance-tests.md` says which scenarios must be re-run. Device results are reported only if they were actually observed.
