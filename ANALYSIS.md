# Analysis: Building Stack Projects from Lock Files in Nix

## Executive Summary

This document compares approaches for building Haskell stack projects in Nix:
1. **Current nixpkgs approach** (`buildStackProject`) — Broken by design
2. **IFD approach** (this project, Milestone 5) — Working PoC, but not Hydra-compatible
3. **RFC 92 approach** (future, Milestone 6) — Full solution with dynamic derivations

## 1. Current State: buildStackProject Problems

The current nixpkgs `buildStackProject` function (`pkgs/development/haskell-modules/generic-stack-builder.nix`) has fundamental issues:

### Problems

| Problem | Impact |
|---------|--------|
| `__noChroot = true` | Disables sandbox, breaks security model |
| Network access at build time | Downloads arbitrary packages during build |
| Not reproducible | Same inputs can produce different outputs |
| Not cacheable | Binary cache cannot store results |
| Hydra incompatible | Cannot be built on Hydra infrastructure |

### Why It Exists

Stack projects have complex dependency graphs that don't align with nixpkgs' haskellPackages. Rather than solving the dependency resolution problem, `buildStackProject` sidesteps it by letting Stack do everything at build time — sacrificing reproducibility for convenience.

## 2. IFD Approach (This Project)

This project demonstrates a working alternative using Import From Derivation (IFD).

### Architecture

```
EVAL TIME                          BUILD TIME
=========                          ==========

stack.yaml.lock (JSON)
        │
        ▼
Parse lock file ────────────────────────────────────────┐
        │                                               │
        ▼                                               │
Fetch snapshot YAML (FOD) ◄─────────────────────────────┤
        │                                               │
        ▼                                               │
Parse snapshot (IFD: yq + readFile) ◄───────────────────┤
        │                                               │
        ▼                                               │
For each extra-dep:                                     │
  ├─ Fetch tree blob (FOD) ◄────────────────────────────┤
  ├─ Parse tree (IFD: parse-pantry-tree + readFile) ◄───┤
  ├─ Fetch file blobs (FODs) ◄──────────────────────────┤
  └─ Run cabal2nix (IFD) ◄──────────────────────────────┤
        │                                               │
        ▼                                               │
Create haskellPackages overlay                          │
        │                                               │
        ▼                                               │
Build project ──────────────────────────────────────────┘
```

### Key Insight: Two-Phase Dependency Extraction

The main challenge was avoiding infinite recursion when creating a haskellPackages overlay. The solution:

**Phase 1**: Extract dependencies OUTSIDE the overlay
- Run cabal2nix on each package source
- Capture dependency names as strings (not derivations)
- Uses IFD, but doesn't trigger overlay evaluation

**Phase 2**: Create overlay with explicit dependencies
- Use `callPackage` with pre-computed dependency lists
- Dependencies resolved lazily via the scope
- No IFD inside the overlay = no recursion

### What Works

- Extra-deps fetched from Casa (content-addressed, cacheable)
- Sandboxed builds (no `__noChroot`)
- Reproducible (all hashes pinned)
- Per-package caching (each dep is a separate derivation)
- Main project builds successfully

### What Doesn't Work

| Limitation | Reason |
|------------|--------|
| Hydra incompatible | IFD blocks the evaluator |
| `--dry-run` fails | IFD must run to compute the build graph |
| Slow initial eval | Parses snapshot YAML + runs cabal2nix for each dep |
| Snapshot versions | Currently falls back to nixpkgs versions |

### IFD Usage Points

1. `parse-snapshot.nix`: Converts YAML → JSON with yq, reads result
2. `reconstruct-package.nix`: Parses pantry tree blob, reads manifest
3. `extract-cabal-deps.nix`: Runs cabal2nix, imports generated .nix

## 3. RFC 92 Approach (Future)

RFC 92 "Plan Dynamism" (dynamic derivations) enables a solution without IFD.

### How It Works

Dynamic derivations allow a build to produce a `.drv` file that Nix then builds. This moves IFD-like computation from eval time to build time.

```
EVAL TIME (pure, instant)           BUILD TIME (RFC 92)
=========================           ===================

stack.yaml.lock ──────────────────► Planner derivation
        │                                   │
        ▼                                   ▼
Known: snapshot URL+hash            Parse snapshot YAML
       extra-dep tree hashes        Parse tree blobs
                                    Generate .drv file
                                            │
                                            ▼
                                    Build the .drv
                                    (fetch blobs, compile)
                                            │
                                            ▼
                                    Final binary
```

### Key Mechanism

The planner derivation outputs a `.drv` file (using `outputHashMode = "text"` for content-addressing). Nix builds this `.drv` automatically.

```nix
planDrv = runCommand "plan.drv" {
  outputHashMode = "text";
  outputHashAlgo = "sha256";
} ''
  # Parse snapshot, generate Nix expression
  # Run nix-instantiate to produce .drv
  ${plannerScript} > $out
'';

finalOutput = builtins.outputOf planDrv.outPath "out";
```

### Required Nix Features

```nix
experimental-features = [
  "nix-command"
  "flakes"
  "ca-derivations"       # Content-addressed outputs
  "dynamic-derivations"  # RFC 92 itself
];
```

### Benefits

| Aspect | RFC 92 Approach |
|--------|-----------------|
| Pure evaluation | Yes — no IFD blocking |
| Hydra compatible | Yes |
| `--dry-run` works | Yes |
| Sandboxed | Yes |
| Reproducible | Yes |
| Binary cache | Full support |

## 4. Casa-Native Benefits

[Casa](https://casa.stackage.org) (Content-Addressable Storage Archive) stores every Hackage file by SHA256 hash.

### Why Casa Matters

1. **Content-addressed**: Every blob has a known hash
2. **Deduplication**: Common files stored once
3. **Mirrorable**: Trustless mirrors (hash verifies content)
4. **FOD-friendly**: Perfect fit for Nix fixed-output derivations

### Pantry Tree Format

Stack's lock file contains "pantry tree" hashes — manifests of `(filepath, sha256, size)` for each package. This enables:

1. Fetch tree blob from Casa (FOD, hash known)
2. Parse tree to get file list
3. Fetch each file blob (FOD per file, all hashes known)
4. Reassemble package directory

No hash mismatches possible — every piece of data has a known SHA256.

## 5. Comparison Table

| Aspect | `buildStackProject` | IFD approach | RFC 92 approach |
|--------|---------------------|--------------|-----------------|
| Sandboxed | No (`__noChroot`) | Yes | Yes |
| Reproducible | No (network at build) | Yes | Yes |
| Eval-time blocking | No | Yes (IFD) | No |
| Hydra compatible | No | No | Yes |
| `--dry-run` works | Yes | No | Yes |
| Binary cache | No | Partial | Full |
| Nix version | Any | Any | Experimental |
| Complexity | Low | Medium | Medium |

## 6. Recommendations

### For Users Today

Use the IFD approach (this project) if:
- You don't need Hydra builds
- You can tolerate slower initial evaluation
- You want sandboxed, reproducible builds

### For Nixpkgs

1. **Short term**: Document that `buildStackProject` is fundamentally broken
2. **Medium term**: Adopt the IFD approach as `buildStackProjectFromLock`
3. **Long term**: Migrate to RFC 92 when it stabilizes

### For Stack/Pantry Upstream

Consider:
1. Outputting dependency graphs in machine-readable format
2. Documenting the pantry tree binary format
3. Providing a Casa mirror/fallback mechanism

## 7. Implementation Status

| Milestone | Status | Notes |
|-----------|--------|-------|
| 1. Pantry tree parser | Complete | Haskell binary parser |
| 2. Casa blob fetcher | Complete | `fetchCasaBlob` FOD |
| 3. Lock file parser | Complete | Pure Nix, no IFD |
| 4. Package reconstruction | Complete | Tree → files → directory |
| 5. IFD-based build | Complete | Working PoC |
| 6. RFC 92 port | Not started | Needs experimental Nix |
| 7. Analysis document | Complete | This document |

## Appendix: Key Files

```
stix/
├── nix/
│   ├── build-stack-project-from-lock.nix  # Main entry point
│   ├── mk-snapshot-package-set.nix        # Two-phase overlay creation
│   ├── extract-cabal-deps.nix             # Dependency extraction (IFD)
│   ├── parse-lock.nix                     # Lock file parser (pure)
│   ├── parse-snapshot.nix                 # Snapshot YAML parser (IFD)
│   ├── reconstruct-package.nix            # Casa → source directory (IFD)
│   └── fetch-casa-blob.nix                # Casa fetcher (FOD)
├── src/StackLock/
│   └── PantryTree.hs                      # Binary parser library
├── app/
│   └── ParsePantryTree.hs                 # CLI tool
└── tests/
    └── fixtures/with-extra-dep/           # Test project
```
