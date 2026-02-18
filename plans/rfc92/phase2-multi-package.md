# Phase 2: Multiple Packages with Dependencies

**Status**: IN PROGRESS (partially validated)

## Goal

Build multiple extra-deps where some depend on others. The planner must:
1. Parse all tree blobs
2. Determine build order (topological sort by dependencies)
3. Compile packages in correct order
4. Register each in a growing package database

## Test Command

```bash
just test-rfc92-full
# Or directly:
nix-build nix/rfc92/build-full-project.nix -A default
```

## Current State

The original plan claims this is done, but there were reports of:
- Regression to IFD patterns
- Hard-coding to test fixtures
- Lost context causing architectural violations

**Action**: Re-verify the current implementation against RFC92-CONSTRAINTS.md

## Technical Challenges

### Challenge 1: Dependency Discovery

How do we know package A depends on package B?
- Option A: Run cabal2nix inside planner, parse output
- Option B: Parse .cabal files directly (need a parser)
- Option C: Hardcode for test, defer general solution

Current approach: Option A (cabal2nix in planner)

### Challenge 2: Build Order

Given dependency graph, compute topological order.
- Can use `tsort` or implement in bash/python in planner
- Must handle cycles (usually test deps - disable tests)

### Challenge 3: Growing Package Database

Each package needs access to previously-built packages:
```bash
ghc-pkg init db
# Build A, register in db
# Build B with --package-db=db, register in db
# etc.
```

The planner must generate a derivation that does this sequentially,
OR generate separate derivations with explicit dependencies.

## Key Files

- `nix/rfc92/build-full-project.nix` - current attempt
- `nix/rfc92/build-stack-project.nix` - alternative approach

## Verification Checklist

Before marking complete:
- [ ] No `builtins.readFile` on derivation outputs (grep for IFD)
- [ ] No `import <nixpkgs>` in generated code
- [ ] Works with different test projects (not just with-extra-dep)
- [ ] Dependencies resolved correctly (not hardcoded)

## If Stuck

1. Re-read RFC92-CONSTRAINTS.md
2. Simplify: try just TWO packages first
3. Check if the "cannot import nixpkgs" constraint is being violated
4. Consider: is the complexity worth it vs IFD+caching approach?
