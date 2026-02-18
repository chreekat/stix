# Phase 3: Snapshot Packages from Casa

**Status**: NOT STARTED

## Goal

Fetch ALL needed packages from the snapshot via Casa, not just extra-deps.
This fulfills Goal 1: "stack.yaml.lock is the source of truth."

Currently, snapshot packages fall back to nixpkgs versions. This phase
changes that to fetch snapshot versions from Casa.

## Prerequisites

- Phase 2 complete (multi-package builds working)

## Test Command

```bash
# TBD - need a test that verifies snapshot versions are used
nix-build nix/rfc92/build-stack-project-rfc92.nix -A default
```

## Technical Approach

1. Parse snapshot YAML (already done in planner)
2. For each package in snapshot, extract pantry-tree hash
3. Same flow as extra-deps: fetch tree blob, parse, fetch files, assemble
4. Challenge: snapshot has ~3000 packages, most aren't needed

## The "Which Packages?" Problem

LTS-22.44 has 3348 packages. We don't want to build all of them.

Options:
1. **Build all** - wasteful but simple (first build slow, then cached)
2. **Parse .cabal files** - compute transitive closure of build-depends
3. **Let cabal solve** - create local repo, run `cabal build --dry-run`
4. **Two-phase** - cabal plan export, then build only needed packages

Recommendation: Start with option 1 (build all), optimize later.

## Key Constraint

Remember: cannot use cabal-install or stack inside the planner in the
normal way, because we can't import nixpkgs. Would need to pass
cabal-install as a store path like we do with GHC.

## Open Questions

- How to handle packages that need system libraries (zlib, openssl)?
- How to handle packages with custom Setup.hs?
- Performance: is building 3000 packages in one derivation feasible?

## Files to Create/Modify

- `nix/rfc92/fetch-snapshot-packages.nix` - fetch all snapshot sources
- `nix/rfc92/build-stack-project-rfc92.nix` - integrate snapshot packages
