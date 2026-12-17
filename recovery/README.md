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

Recovery is intentionally not applied to explicitly identified subagent
traffic, strict reasoning routes, or standalone compaction requests.
It cannot silently replay a stream after downstream commit, and does not
recover arbitrary WebSocket failures or connection drops without a
structured error. A replay stream must finish within the existing upstream
buffer limits before it can be selected. This overlay adds no recovery logs.

The gateway sees the current Responses request and the selected relay for
that request. Producer-side collaboration delivery also needs the effective
child target before the parent model is given the collaboration tool schema.
This overlay keeps the existing encrypted protocol for all targets.

## Optional Codex runtime plaintext patch

For an OpenAI parent calling a child that is explicitly known not to support
OpenAI encrypted collaboration arguments, apply
`recovery/codex-v2-plaintext.patch` to the matching OpenAI Codex source checkout
and launch that patched runtime with `CODEX_V2_PLAINTEXT=1`. The patch changes
both the `spawn_agent`, `send_message`, and `followup_task` schemas and their
delivery path. Without the environment variable, encrypted delivery remains
unchanged. Unknown targets must keep the variable unset; the Codex++ gateway
cannot safely infer a child's capability.

Run `recovery/Test-CodexPlaintext.ps1 -Source <clean Codex checkout>` to verify
application, formatting, and reversible cleanup. The test refuses a dirty
checkout and never changes the source after a successful run.

The earlier configuration-backed prototype,
`recovery/codex-v2-message-delivery.patch`, is applied by
`recovery/Apply-Codex-MessageDelivery.ps1`. It adds
`[features.multi_agent_v2].message_delivery = "plaintext"` to control schema
annotations and argument routing, but does not persist a portable-message
decision or change replay to ordinary user messages. Run
`recovery/Test-CodexMessageDelivery.ps1 -Source <clean Codex checkout>` to
verify reversible application. The full patch is pinned to Codex base revision
`065e18b04021008e2e7d504db8dc50275f589f73`; unknown revisions fail closed. The
default remains `encrypted`.

For the complete portable-message implementation, use
`recovery/codex-v2-portable-message-delivery.patch` with
`recovery/Apply-CodexPortableMessage.ps1`. This version is based on official
Codex `rust-v0.166.0` commit
`6ff1e1ca3b30fc8b914720681fcf5fe62e95f856` and additionally records the
plaintext decision on each communication, rendering it as a normal user message
on replay instead of an OpenAI-only `agent_message`. Verify it with
`recovery/Test-CodexPortableMessage.ps1 -Source <clean Codex checkout>`.

These optional runtime patches require an explicit deployment setting. They
do not discover effective child-target capabilities and do not by themselves
complete issue #6. Keep encrypted delivery for targets with unknown capability.
The portable patch recognizes the configured tool namespace (including
`agents`), preserves genuine ciphertext, and retains the official empty-marker
behavior.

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
From the upstream root run
`cargo build --locked --release -p codex-plus-manager --bin codex-plus-plus`.
Then run this repository's `recovery/Build-Package.ps1` with `-Source`
pointing to the upstream checkout, `-OfficialExe` pointing to the untouched
official executable, and `-Output` pointing to a new directory. The package
records the official executable's SHA-256 and the installer verifies that exact
file before switching launchers.
`recovery/Test-Installer.ps1 -OfficialExe <path>` exercises the launcher
lifecycle against an isolated copy of the verified official executable.

`recovery/Test-Recovery.ps1` is the repository-level verification entry point.
It runs the installer lifecycle, extension tests, and gateway tests when the
matching clean checkout is available. Use `-SkipRust` when the Rust dependency
cache is unavailable; the script still reports the installer and JavaScript
checks. It also runs `Test-PortableMessageContract.ps1`, a standalone fixture
check of the expected wire shape. That fixture does not execute the Rust
implementation; use the runtime's Rust tests and a captured live request to
validate actual delivery.

For a live check, use a disposable Codex home and an empty working directory.
Configure `wire_api = "responses"`, `env_key = "OPENAI_API_KEY"`, an explicitly
plaintext `agents` namespace, and a `worker` role with the model under test.
Give `PORTABLE_E2E_UPSTREAM_BASE_URL` the HTTPS Responses API base (including
`/v1` where required), start `node recovery/Portable-E2E-Proxy.mjs`, and point the
isolated provider at `http://127.0.0.1:18763/v1`. Run in PowerShell 7:

```powershell
.\recovery\Test-PortableMessageLive.ps1 -Binary <patched-codex.exe> `
    -IsolatedHome <disposable-directory> -WorkingDirectory <empty-directory>
```

Set `PORTABLE_E2E_API_KEY` only in the test process environment. The runner finds
the actual child rollout and requires both exact replies from the same child.
The loopback probe logs request shape rather than request content; check that
all three test messages reached the child as user messages with `input_text`
and no encrypted part. Stop the probe after testing.
