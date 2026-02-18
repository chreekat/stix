# stix Goals

## Goal 1: stack.yaml.lock is the Source of Truth

The snapshot and lock file define the exact package versions to use, not nixpkgs.

**Use case**: A stack-first project like `commercialhaskell/stackage-server` can be:
1. Developed and tested with `stack build`
2. Deployed into a NixOS system via `nix build`
3. Both use the *exact same* dependency versions

**Implication**: We cannot use nixpkgs' `haskellPackages` as a base. If a package version differs between nixpkgs and the snapshot, **the snapshot wins**.

## Goal 2: Fast Incremental Builds

Changing the project source should rebuild only the project, not dependencies.

**Requirements**:
- All dependencies are pinned (by the lock file)
- All dependencies are cached (as Nix derivations)
- `nix build` after a source change ≈ `stack build` after a source change

**Implication**: Each dependency must be a separate derivation so Nix can cache them independently.

---

## Why Casa?

stix fetches package sources from [Casa](https://casa.stackage.org) (Content-Addressable Storage Archive), not Hackage tarballs. This is a deliberate choice.

**The lock file already speaks Casa.** Every package in `stack.yaml.lock` has a `pantry-tree` hash — a reference to a Casa blob that lists all files in that package with their SHA256 hashes. This is Stack's native format.

If we used Hackage tarballs instead, we'd need to either:
1. Maintain a separate mapping of package versions → tarball hashes (duplicating `all-cabal-hashes`)
2. Or compute hashes at build time (requiring IFD or network access)

Casa sidesteps this entirely. The lock file is self-contained: it has all the hashes we need to fetch every file as a Nix fixed-output derivation.

**Comparison with nixpkgs:**

nixpkgs uses `all-cabal-hashes` + `hackage2nix` to pre-generate 751K lines of `hackage-packages.nix` offline. This works, but:
- It's a separate source of truth from the lock file
- Version skew is possible between nixpkgs and your lock file
- Maintenance burden on nixpkgs maintainers

For stix, Casa means the lock file is the *only* source of truth. No external hash database, no version skew, no maintenance burden.

---

## Current State vs Goals

| Aspect | Current Implementation | Goal |
|--------|----------------------|------|
| Package versions | From nixpkgs | From snapshot |
| Extra-deps | From Casa ✓ | From Casa ✓ |
| Snapshot packages | From nixpkgs ✗ | From Casa |
| Incremental rebuilds | Yes ✓ | Yes ✓ |

## What's Missing

To fulfill Goal 1, we need to:

1. **Fetch the snapshot YAML** (FOD, hash already in lock file)
2. **Parse the snapshot** to get all package versions
3. **Fetch ALL needed packages from Casa**, not just extra-deps
4. **Build from snapshot versions**, not nixpkgs versions

## Open Questions

### Q1: How do we know which packages we need?

The snapshot contains hundreds of packages. Options:
- **Build all of them** — wasteful but simple
- **Dependency analysis** — parse .cabal files to compute transitive deps
- **Let Cabal solve** — provide all sources, let `cabal build` figure it out

### Q2: Why does stack.yaml.lock exist?

The lock file pins:
- The exact snapshot URL + hash (so the snapshot itself is reproducible)
- Extra-deps with their pantry-tree hashes

Without the lock file, `resolver: lts-22.44` could theoretically change if Stackage modified the snapshot (they don't, but the lock guarantees it).

### Q3: Snapshot packages vs Casa — SOLVED

The snapshot YAML contains pantry-tree hashes for ALL packages:
```yaml
- hackage: aeson-2.2.3.0@sha256:...,size
  pantry-tree:
    sha256: abc123...
    size: 1234
```

This means we can fetch every snapshot package from Casa, exactly like extra-deps.

---

## Revised Architecture

```
  stack.yaml.lock (JSON)
         │
         ▼
  ┌─────────────────────────────────────┐
  │ Parse lock file (eval time)         │
  │ → snapshot URL + hash               │
  │ → extra-deps with pantry-tree hashes│
  └─────────────────────────────────────┘
         │
         ▼
  ┌─────────────────────────────────────┐
  │ Fetch snapshot YAML (FOD)           │
  │ Hash known from lock file           │
  └─────────────────────────────────────┘
         │
         ▼
  ┌─────────────────────────────────────┐
  │ Parse snapshot (IFD or RFC 92)      │
  │ → 3000+ packages with pantry-tree   │
  │ → Merge with extra-deps (override)  │
  └─────────────────────────────────────┘
         │
         ▼
  ┌─────────────────────────────────────┐
  │ For each needed package:            │
  │ 1. Reconstruct source from Casa     │
  │ 2. Build as Nix derivation          │
  │ (Each is cached independently)      │
  └─────────────────────────────────────┘
         │
         ▼
  ┌─────────────────────────────────────┐
  │ Build main project                  │
  │ With snapshot-versioned deps        │
  └─────────────────────────────────────┘
```

## Remaining Challenge: Which Packages Do We Need?

LTS-22.44 has 3348 packages. We don't want to build all of them.

**Options**:

1. **Build all** — Simple but wasteful (one-time cost, then cached)

2. **Parse .cabal files** — Compute transitive closure of dependencies
   - Need a .cabal parser in Nix (or use IFD with cabal-plan)
   - Complex but precise

3. **Let Cabal solve at build time** — Create local package DB, run `cabal build`
   - Loses per-package caching (one big derivation)
   - But source fetches are still cached (FODs)

4. **Two-phase build** —
   - Phase 1: `cabal build --dry-run` to get the build plan (IFD or RFC 92)
   - Phase 2: Build only the packages in the plan

**Decision**: Option 1 (build all) for now.

- This matches nixpkgs, which builds most of Hackage
- First build is slow, but everything is cached after
- Dependency analysis comes later, using `cabal` or `stack` (not reinventing)
- If needed, we can modify cabal/stack to dump dependency info
