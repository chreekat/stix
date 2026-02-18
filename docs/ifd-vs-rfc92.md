# IFD vs RFC 92: Two Approaches to Building Stack Projects

This document compares two approaches to building Haskell Stack projects from lock files in Nix:

1. **IFD (Import From Derivation)** - The traditional approach
2. **RFC 92 (Dynamic Derivations)** - The new approach using Nix's experimental features

## The Problem Both Solve

A `stack.yaml.lock` file contains:
- Snapshot URL + SHA256 (points to a YAML file with ~3000 packages)
- Extra-deps with pantry tree hashes (binary blobs listing files)

To build, we need to:
1. Parse the lock file (YAML)
2. Fetch and parse the snapshot (YAML)
3. Fetch and parse pantry tree blobs (binary → file list with SHA256s)
4. Fetch individual file blobs from Casa
5. Assemble sources and compile with GHC

The challenge: **we don't know what to fetch until we parse the tree blobs**, but parsing requires running code, which Nix normally only does at build time.

## The Fundamental Difference: Data Flow

### IFD: Data flows backward (build → eval)

```
EVALUATION TIME                        BUILD TIME
───────────────────────────────────────────────────────

lock file ──→ derivation ─────────────→ runs, produces
              to parse                   parsed JSON
                  │                           │
                  │     ◄─────────────────────┘
                  │     (IFD: import result)
                  ▼
            Nix evaluation
            continues with
            parsed data
                  │
                  ▼
            generate all
            fetch/build derivations
                  │
                  └──────────────────────→ build everything
```

**IFD blocks evaluation**, runs a derivation, reads its output back into the evaluator, then continues. Data flows from build time back to eval time.

### RFC 92: Data flows forward only (eval → build → build)

```
EVALUATION TIME                        BUILD TIME
───────────────────────────────────────────────────────

lock file ──→ planner ────────────────→ planner runs:
              derivation                 • parse tree blobs
              (opaque)                   • discover file hashes
                  │                      • generate Nix expression
                  │                      • nix-instantiate → .drv
                  │                            │
                  │                            ▼
                  │                      .drv file (output)
                  │                            │
                  └─── builtins.outputOf ─────→ Nix scheduler
                       (placeholder)           reads .drv, builds it
                                                    │
                                                    ▼
                                              fetch blobs,
                                              compile with GHC
```

**Evaluation completes immediately** with an opaque reference. The planner runs at build time, discovers what needs to be fetched, and produces a new derivation. The scheduler then builds that derivation.

## Code Comparison

### IFD Approach

```nix
# Parse tree blob and import result back into Nix
let
  treeJson = pkgs.runCommand "tree.json" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    python3 ${./parse-pantry-tree.py} < ${treeBlob} > $out
  '';

  # IFD happens here - evaluation BLOCKS until treeJson is built
  fileList = builtins.fromJSON (builtins.readFile treeJson);

  # Now we can use the parsed data in Nix
  fetchers = map (f: pkgs.fetchurl {
    url = "https://casa.stackage.org/${f.sha256}";
    sha256 = f.sha256;
  }) fileList;

in pkgs.runCommand "package-source" {} ''
  mkdir -p $out
  ${lib.concatMapStrings (f: "cp ${f.fetcher} $out/${f.path}\n")
    (lib.zipListsWith (a: b: { path = a.path; fetcher = b; }) fileList fetchers)}
'';
```

### RFC 92 Approach

```nix
let
  planner = pkgs.stdenv.mkDerivation {
    name = "package-source.drv";

    # Content-addressed output (required for RFC 92)
    __contentAddressed = true;
    outputHashMode = "text";
    outputHashAlgo = "sha256";

    nativeBuildInputs = [ pkgs.python3 pkgs.nix ];
    requiredSystemFeatures = [ "recursive-nix" ];

    inherit treeBlob;

    buildCommand = ''
      export HOME=$TMPDIR

      # Parse AT BUILD TIME - result stays at build time
      python3 ${./parse-pantry-tree.py} < $treeBlob > files.json

      # Generate a Nix expression that fetches all discovered files
      generate-nix-expression files.json > build.nix

      # Instantiate to create the .drv
      nix-instantiate build.nix > $out
    '';
  };

  # Opaque reference - content unknown until planner builds
  dynamicOutput = builtins.outputOf planner.outPath "out";

in pkgs.runCommand "package-source" {} ''
  cp -r ${dynamicOutput} $out
'';
```

## Comparison Table

| Aspect | IFD | RFC 92 |
|--------|-----|--------|
| **Eval purity** | Impure (must build during eval) | Pure (all derivations known at eval) |
| **`nix build --dry-run`** | Broken (must build to evaluate) | Works correctly |
| **Hydra compatibility** | No (IFD is banned) | Yes |
| **Eval caching** | Cannot cache (depends on builds) | Fully cacheable |
| **Required Nix features** | None (works everywhere) | `ca-derivations`, `dynamic-derivations`, `recursive-nix` |
| **Debugging** | Easier (can `builtins.trace` parsed data) | Harder (data is opaque until built) |
| **Mental model** | Parse, then generate | Generate a parser-generator |
| **Maturity** | Stable, widely used | Experimental (as of 2024) |

## Key Insights

### 1. RFC 92 requires a different architecture

With IFD, you can write:
```nix
let data = builtins.fromJSON (builtins.readFile (runCommand ...));
in use data here
```

With RFC 92, you **cannot** get data back to eval time. Instead, you must:
```nix
let
  planner = mkDerivation { /* produces .drv that uses the data */ };
in builtins.outputOf planner.outPath "out"
```

The planner is a **meta-derivation** that produces other derivations.

### 2. The planner generates Nix code

In RFC 92, the planner must generate a complete Nix expression that:
- Contains all discovered data (file hashes, paths, etc.)
- Creates FODs for fetching
- Creates the final build derivation

This is done via template substitution or string generation, then `nix-instantiate`.

### 3. Dependencies must be explicit

In IFD, dependencies are resolved by Nix normally. In RFC 92's generated derivations, you must use `builtins.storePath` to reference store paths:

```nix
# In generated Nix expression
let
  ghc = builtins.storePath "/nix/store/...-ghc-9.10.3";
  curl = builtins.storePath "/nix/store/...-curl-8.x";
in ...
```

Without `builtins.storePath`, the paths are just strings with no dependency tracking.

### 4. The planner runs inside a sandbox

The planner derivation runs in a normal Nix sandbox with:
- `recursive-nix` feature enabled (allows `nix-instantiate` inside)
- `HOME=$TMPDIR` (for nix's cache directory)
- No network access (except for FODs it depends on)

## When to Use Each

### Use IFD when:
- You need maximum compatibility (older Nix, no experimental features)
- You're not targeting Hydra
- You want simpler debugging
- The IFD overhead is acceptable for your use case

### Use RFC 92 when:
- You need Hydra compatibility
- Pure evaluation is required
- You want `--dry-run` and eval caching to work
- You're willing to use experimental Nix features

## Files in This Project

### IFD Implementation
- `nix/build-stack-project-from-lock.nix` - Main entry point
- `nix/reconstruct-package.nix` - Reconstructs package from tree blob (uses IFD)
- `nix/parse-lock.nix` - Parses lock file (uses IFD)

### RFC 92 Implementation
- `nix/rfc92/validate-single-package.nix` - Source assembly validation
- `nix/rfc92/validate-compile.nix` - Full GHC compilation validation
- `nix/rfc92/compile-template.nix.in` - Template for generated derivation
- `nix/rfc92/build-stack-project.nix` - Full stack project (in progress)

## Required Nix Configuration for RFC 92

```nix
# In NixOS configuration or nix.conf
nix.settings.experimental-features = [
  "nix-command"
  "flakes"
  "ca-derivations"
  "dynamic-derivations"
  "recursive-nix"
];
```

## Known Limitations of RFC 92 Approach

### Cannot import nixpkgs inside recursive-nix

When the planner runs `nix-instantiate` inside the recursive-nix sandbox, it cannot `import <nixpkgs>` because:

1. Evaluating nixpkgs creates derivations for stdenv, etc.
2. These derivation paths already exist in the Nix store (mounted read-only in sandbox)
3. `nix-instantiate` fails with "store path already exists in the sandbox"

**Implication**: We cannot use `haskellPackages.mkDerivation` or `callCabal2nix` inside the planner. Instead, we use `builtins.derivation` directly and run `Setup.hs` manually.

This means the RFC 92 builder is simpler than the nixpkgs Haskell builder:
- ✅ Compiles packages correctly
- ❌ No automatic Haddock generation
- ❌ No test running
- ❌ No pkgconfig/system library detection
- ❌ No nixpkgs-specific patches

For most stack projects, this is fine since stack.yaml.lock pins exact versions.

### Workarounds being explored

1. **Pre-compute builder at eval time**: Create the mkDerivation structure at eval time, pass only the builder script and dependencies to the planner
2. **Use separate Nix store**: Run `nix-instantiate --store /tmp/store` to avoid conflicts
3. **Generate JSON, not Nix**: Have the planner output JSON, then use it at eval time (but this is essentially IFD)

## References

- [RFC 92: Plan Dynamism](https://github.com/NixOS/rfcs/pull/92)
- [Nix Dynamic Derivations Tracking Issue](https://github.com/NixOS/nix/issues/6316)
- [obsidiansystems/sandstone](https://github.com/obsidiansystems/sandstone) - Production RFC 92 example
