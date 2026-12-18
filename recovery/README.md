# Codex++ recovery overlay

The gateway target for spec #1 is Codex++ v2.9.12, commit
`75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8` in
`BigPizzaV3/CodexPlusPlus`. The AGPL-3.0 recovery overlay is separate from
the MIT MultiAgent V2 extension.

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
A separate-process fixture verifies that a child retains Portable Mode when
the gateway process is replaced, while the parent still sends its original
history and the fixture rollout remains byte-for-byte unchanged.

After building the manager, run `recovery/Test-SessionPreservation.ps1
-Source <patched Codex++ checkout> -Release` in PowerShell 7. It runs the
gateway against a loopback relay which rejects the original request and all
three retries. It checks the original error, unchanged rollout and index,
and the same output from the product's session reader and Markdown exporter
before and after exhaustion. The verifier seeds only a temporary test home.

## Recovery scope

The overlay accepts the exact `invalid_encrypted_content` code from an
HTTP 400/422 response or a structured Responses SSE failure before any bytes
are committed downstream. It removes nonempty string `encrypted_content`
fields on direct reasoning input items. Function/tool outputs, collaboration
ciphertext, compaction checkpoints, and unknown opaque items remain unchanged;
they cannot trigger recovery on their own. Paginated requests are not rewritten.
Portable Mode stores an empty marker keyed by
thread UUID in Codex++ application state, outside the original rollout.
If the marker cannot be written, the current recovered response is still
returned. Subsequent requests may need recovery again until the state
directory becomes writable.

For identified subagents, recovery requires an explicit thread ID and a
distinct, valid parent thread ID. Missing or conflicting identities do not
fall back to a shared session ID. Recovery is not applied to strict reasoning
routes or standalone compaction requests.
It cannot silently replay a stream after downstream commit, and does not
recover arbitrary WebSocket failures or connection drops without a
structured error. Even in the default streaming mode, the gateway holds
eligible first-attempt responses until an upstream terminal event, covering
failures after upstream text output. This works with ordinary network retry
turned off. Eligible responses therefore do not display text incrementally
unless the buffer limit is reached; requests outside recovery keep the
configured response mode. Past the existing 32 MiB or 300-second buffering
limit, the gateway falls back to forwarding the original stream. A replay
must complete within those limits before it can replace the original. This
overlay adds no recovery logs.

The gateway sees the current Responses request and the selected relay for
that request. Producer-side collaboration delivery also needs the effective
child target before the parent model is given the collaboration tool schema.
This overlay keeps the existing encrypted protocol for all targets.

## Optional Codex runtime plaintext patch

Use `recovery/codex-v2-portable-message-delivery.patch` with
`recovery/Apply-CodexPortableMessage.ps1`. This version is based on official
Codex `rust-v0.166.0` commit
`6ff1e1ca3b30fc8b914720681fcf5fe62e95f856` and additionally records the
plaintext decision on each communication, rendering it as a normal user message
on replay instead of an OpenAI-only `agent_message`. Verify it with
`recovery/Test-CodexPortableMessage.ps1 -Source <clean Codex checkout>`.

The portable patch reads the effective recipient provider's explicit
`capabilities.collaboration_transport = "plaintext"` setting. Preparation tools
resolve the child configuration or existing canonical target before a plaintext
producer is exposed. The returned profile binds the target and the subsequent
plaintext tool schema accepts that profile and a message. Execution verifies the
effective capability again. Unknown capabilities retain encrypted delivery.

The original collaboration tools keep their encrypted schemas. The
`message_delivery` prototype setting alone does not authorize portable delivery.
The portable patch recognizes the configured tool namespace (including
`agents`), preserves genuine ciphertext, and retains the official empty-marker
behavior. Capability-gating acceptance requires runtime and live wire checks.

For example, in the existing configuration of a custom provider that requires
plaintext collaboration, add the following capability. Omit it for providers
whose capabilities are unknown.

```toml
[model_providers.example.capabilities]
collaboration_transport = "plaintext"
```

`codex-v2-plaintext.patch` and `codex-v2-message-delivery.patch` are historical
prototypes with global switches. They are not suitable for mixed targets.

## Windows x64 package

The launcher supports the exact official v2.9.12 Windows x64 executable.
It verifies that executable and each release payload by SHA-256. Shut down
the existing Codex++ process before switching launchers.

Extract the complete package and double-click `Install-and-Launch.cmd`, or
run the following in PowerShell 7. The package includes the prebuilt core
and the independent extension directory. Rust and Node are needed only to
build the package.

```powershell
.\Install-Recovery.ps1
& "$env:LOCALAPPDATA\CodexPlusPlus\opaque-recovery\Recovery.ps1" -Action Launch
```

For a portable official installation, add `-InstallDir C:\path\to\official`
to the first command. Run the installer from a new package to update. Run
the installed `Recovery.ps1` with `-Action Rollback` to select the previous
package or `-Action Uninstall` to clear the launcher selection. The official
executable stays in place throughout. Cached recovery versions remain in
the launcher's `versions` directory after uninstall.

For standalone use, verify the extracted files against
`recovery-package.json` and launch `codex-plus-plus.exe` from that directory.
Keep `user_scripts` alongside the executable so Codex++ can discover the
extension. The extension can also be installed separately through the
Codex++ extension manager.

To build from source, apply the overlay as above. In the upstream
`apps/codex-plus-manager` directory run `npm ci` and `npm run vite:build`.
Then run this repository's `recovery/Build-Package.ps1` with `-Source`
pointing to the upstream checkout, `-OfficialExe` pointing to the untouched
official executable, and `-Output` pointing to a new directory. The script runs
the locked Cargo release build and packages the executable reported by Cargo.
The package records the official executable's SHA-256 and the installer verifies that exact
file before switching launchers.
`recovery/Test-BuildPackage.ps1 -Source <patched checkout> -OfficialExe <path>`
checks artifact selection and build failures without compiling the application.
`recovery/Test-Installer.ps1 -OfficialExe <path>` exercises the launcher
lifecycle against an isolated copy of the verified official executable.

Run `recovery/Test-RecoveryDesktop.ps1 -Binary <packaged-codex-plus-plus.exe>`
in PowerShell 7 with Node available to verify the packaged Windows manager.
It uses an isolated home, WebView directory, state directory, and loopback
ports; the test does not use existing accounts or connect to a running Codex
debug target. The fixture uses default streaming settings and sends partial
text followed by an opaque-state error after the normal commit window. The
runner checks recovery and then starts a new manager on the
same test state to verify that it uses Portable Mode without retrying.
Use `-RetryAfterSeconds 1` to verify that the gateway delays the retry, or
`-RetryAfterSeconds 31` to verify that an over-budget delay returns the original
error without retrying.
Use `-StartupOnly` to check that the selected manager owns its gateway
listener without exercising recovery.

`recovery/Test-Recovery.ps1` is the repository-level verification entry point.
It runs the installer lifecycle, extension tests, and gateway tests when the
matching clean checkout is available. Use `-SkipRust` when the Rust dependency
cache is unavailable; the script still reports the installer and JavaScript
checks. It also runs `Test-PortableMessageContract.ps1`, a standalone fixture
check of the expected wire shape. That fixture does not execute the Rust
implementation; use the runtime's Rust tests and a captured live request to
validate actual delivery.

For a live check, use a disposable Codex home and an empty working directory.
Configure `wire_api = "responses"`, `env_key = "OPENAI_API_KEY"`,
`capabilities.collaboration_transport = "plaintext"` on the test provider, the
`agents` tool namespace, and a `worker` role with the model under test.
Give `PORTABLE_E2E_UPSTREAM_BASE_URL` the HTTPS Responses API base (including
`/v1` where required), start `node recovery/Portable-E2E-Proxy.mjs` with stdout
redirected to a test log, and point the isolated provider at
`http://127.0.0.1:18763/v1`. Run in PowerShell 7:

```powershell
.\recovery\Test-PortableMessageLive.ps1 -Binary <patched-codex.exe> `
    -IsolatedHome <disposable-directory> -WorkingDirectory <empty-directory> `
    -ProbeLog <test-log> -ChildModel <child-model>
```

Set `PORTABLE_E2E_API_KEY` only in the test process environment. The runner finds
the actual child rollout and requires both exact replies from the same child.
The loopback probe logs request shape rather than request content. The runner
checks that all three test messages reached the child as user messages with
`input_text` and no encrypted part, and that both encrypted and profile-bound
plaintext tool schemas were present. Stop the probe after testing.

For a deterministic test with no upstream or real API key, start
`node recovery/Portable-E2E-Mock.mjs` instead of the forwarder. Keep the
provider pointed at the loopback address and set `PORTABLE_E2E_API_KEY`
to a fixture value. The mock expects the same `agents` namespace,
worker role, and runner prompts. Its default child model is
`agnes-2.5-flash`; set `PORTABLE_E2E_CHILD_MODEL` to override it and pass
the same value as `-ChildModel`. Start a fresh mock for each run.

To verify an unknown recipient, use a second isolated configuration with the
same worker role but omit `collaboration_transport` from the provider. Start
the mock with `PORTABLE_E2E_EXPECT_UNKNOWN=1` and pass `-ExpectUnknownTarget`
to the runner. It verifies that preparation is rejected, the original tool
schemas remain encrypted, no plaintext producer is offered, and no child is
started.
