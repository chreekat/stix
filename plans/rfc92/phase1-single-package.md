# Phase 1: Single Package Reconstruction

**Status**: COMPLETE

## Goal

Prove the RFC 92 chain works end-to-end for a single package:
tree blob -> parse -> FODs -> assemble source -> compile with GHC

## Test Command

```bash
just test-rfc92-compile
# Or directly:
nix-build nix/rfc92/validate-compile.nix -A default
```

## What Was Validated

1. Planner parses tree blob at build time (36 files for configurator-pg)
2. Planner generates FODs for each unique file hash (35 FODs)
3. Planner generates assembly + compile derivation
4. `nix-instantiate` produces valid .drv inside sandbox
5. Dynamic derivation builds successfully
6. GHC compiles all 5 modules
7. Library installed with .so and .hi files

## Key Files

- `nix/rfc92/validate-compile.nix` - the working validation
- `nix/rfc92/compile-template.nix.in` - template for generated derivation

## Lessons Learned

1. Use `__contentAddressed = true`, `outputHashMode = "text"`, `outputHashAlgo = "sha256"`
2. Use `requiredSystemFeatures = [ "recursive-nix" ]`
3. Set `HOME=$TMPDIR` before nix-instantiate
4. Use `builtins.storePath` for dependencies in generated code
5. Redirect stderr from nix-instantiate to avoid capturing warnings
6. Use `builtins.derivation` with outputHash for FODs, not `builtins.fetchurl`

## Next Phase

Phase 2: Handle multiple packages with dependency ordering.
