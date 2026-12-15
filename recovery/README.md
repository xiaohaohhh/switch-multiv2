# Codex++ recovery groundwork

The gateway target for spec #1 is Codex++ v2.9.12, commit
`75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8` in
`BigPizzaV3/CodexPlusPlus`. This directory is separate from the MIT
MultiAgent V2 extension. It is not an installable recovery package.

`opaque_failure.rs` is a standalone first slice of #2. It accepts only the
exact `invalid_encrypted_content` error code, on HTTP 400/422 or in a
structured stream failure, and limits reservations to three per request.
It does not inspect unstructured error text or decide which history items
can be discarded.

Remaining gateway integration: in `crates/codex-plus-core/src/protocol_proxy.rs`,
feed structured failures from the non-success HTTP response, buffered SSE,
and pre-commit SSE branches into the same per-request budget. A failure after
output has been committed to the downstream client must not silently replay
that output. Keep the original failure for pass-through and exhaustion.
Do not reuse the upstream `foreign_reasoning` cleanup for Portable History:
its credential-scoped memory and potential removal of compaction records
conflict with spec #1.

Standalone check from the repository root (PowerShell):

```powershell
rustc --edition 2024 --test -D warnings recovery/opaque_failure.rs -o "$env:TEMP/switch-multiv2-opaque-failure-tests.exe"
& "$env:TEMP/switch-multiv2-opaque-failure-tests.exe"
```
