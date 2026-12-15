# Codex++ recovery overlay

The gateway target for spec #1 is Codex++ v2.9.12, commit
`75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8` in
`BigPizzaV3/CodexPlusPlus`. The AGPL-3.0 recovery overlay is separate from
the MIT MultiAgent V2 extension. It is not a prebuilt installable package.

## Build and verify

From this repository's root, apply the overlay to a separate, clean
checkout of the pinned Codex++ revision. Do not run this against an
installed application.

```powershell
& (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') -NoProfile -File .\recovery\Apply-Upstream.ps1 -Source C:\src\CodexPlusPlus
cargo test --manifest-path C:\src\CodexPlusPlus\Cargo.toml --locked -p codex-plus-core --lib protocol_proxy::
node --test extension/tests/protocol.test.mjs
```

The mock relay tests cover HTTP and pre-commit SSE recovery and later use of
Portable Mode on the same thread. The exhaustion test asserts the original
stream bytes and that the relay receives the same portable body each time.

## Recovery scope

The overlay accepts the exact `invalid_encrypted_content` code from an
HTTP 400/422 response or a structured Responses SSE failure before any bytes
are committed downstream. It only removes nonempty string
`encrypted_content` fields on direct reasoning input items; paginated
requests are not rewritten. Portable Mode stores an empty marker keyed by
thread UUID in Codex++ application state, outside the original rollout.

Recovery is intentionally not applied to explicitly identified subagent
traffic, strict reasoning routes, or standalone compaction requests.
It cannot silently replay a stream after downstream commit, and does not
recover arbitrary WebSocket failures or connection drops without a
structured error. A replay stream must finish within the existing upstream
buffer limits before it can be selected. This overlay adds no recovery logs.

Producer-side plaintext capability, packaging and installer lifecycle,
and full launcher-to-relay acceptance testing remain outside this overlay.
