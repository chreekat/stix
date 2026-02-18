# RFC 92 Implementation Plans

## Session Start Protocol

1. Read `../../RFC92-CONSTRAINTS.md` first
2. Run `just test-rfc92-full` to see current state
3. Read the relevant phase plan below
4. Verify your changes don't violate constraints

## Phases

| Phase | Status | Description |
|-------|--------|-------------|
| [Phase 1](phase1-single-package.md) | COMPLETE | Single package (configurator-pg) |
| [Phase 2](phase2-multi-package.md) | IN PROGRESS | Multiple packages with deps |
| [Phase 3](phase3-snapshot-packages.md) | NOT STARTED | Snapshot packages from Casa |
| [Phase 4](phase4-user-api.md) | NOT STARTED | User-facing API |

## Quick Constraint Check

```bash
# Check for IFD patterns in RFC 92 code
grep -r "builtins.readFile" nix/rfc92/ | grep -v "^#"
# Should return nothing

# Check for nixpkgs imports in templates
grep -r "import.*<nixpkgs>" nix/rfc92/
# Should return nothing (or only in top-level test files)
```

## Key Files

- `RFC92-CONSTRAINTS.md` - MUST READ before each session
- `nix/rfc92/` - All RFC 92 implementation code
- `docs/ifd-vs-rfc92.md` - Detailed comparison of approaches
