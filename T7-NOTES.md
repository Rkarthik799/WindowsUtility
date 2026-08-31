# T7 Process Failure Handling

## Implemented behavior

### Engine exits unexpectedly

Flutter listens to the native process exit future as well as stdout, stderr, and request timeouts. An unexpected exit completes every pending request immediately with `ENGINE_EXITED`; the UI does not wait for the original request timeout and never describes an interrupted operation as successful.

The error text is operation-specific:

- A disk scan discards its partial UI tree because the authoritative engine tree no longer exists.
- Package inventory reports that no mutation was requested.
- Package removal warns that completed Windows changes may remain and requires inventory refresh and verification.
- File inspection reports that deletion never started.
- Secure deletion warns that a file may have completed only part of the overwrite sequence and discards the dead engine's selection token.

The Engine panel displays the engine PID and a **Restart engine** action. A successful new handshake restores a usable session while retaining a dismissible record of what was interrupted. The Shred screen automatically registers a fresh Explorer drop target with the replacement engine.

### UI exits

Flutter passes `--parent-pid` when launching the normal engine. A dedicated engine thread holds a process handle and checks it independently of stdin and the synchronous request loop. If the UI disappears, the engine exits even while package removal or secure deletion has blocked the JSON-RPC reader.

The elevated package-removal helper receives the normal engine PID and uses the same monitor. Therefore UI termination ends the normal engine, and normal-engine termination ends its elevated helper. Graceful closing still sends `engine.shutdown`; the parent monitor is the hard-failure backstop.

### UAC is declined

Windows error 1223 maps to a normal result with:

- `cancelled: true`
- `outcome: "cancelled"`
- `failureCode: "UAC_CANCELLED"`
- `removalStarted: false`

No restore point or package mutation step is invoked. Flutter clears the busy state, displays **Removal cancelled**, leaves the inventory intact, and permits another action.

## VM acceptance gates

Use a VM snapshot and perform these tests in normal, non-administrator PowerShell.

### Gate 1: engine crash during a scan

1. Run Windows Utility and start a disk scan on a volume large enough to keep scanning for several seconds.
2. Read the engine PID from the right-side Engine panel.
3. While progress is moving, run:

```powershell
Stop-Process -Id <ENGINE_PID> -Force
```

Expected:

- The UI changes to **Operation interrupted** promptly; it does not hang until the request timeout.
- The message says partial scan results were discarded and no filesystem changes were made.
- Scan progress, cancel controls, and the partial treemap are cleared.
- **Restart engine** starts a new process with a new PID.
- The app returns to **Ready** and can start another scan.
- A dismissible **Recovered after interruption** notice remains until acknowledged.

### Gate 2: UI termination leaves no engine

1. Start Windows Utility and note the Engine PID.
2. Close the application normally and verify:

```powershell
Get-Process -Id <ENGINE_PID> -ErrorAction SilentlyContinue
```

Expected: no output.

Repeat using a forced UI termination from Task Manager. Wait two seconds and run the same command. Expected: no output. This specifically validates the parent-process monitor rather than graceful `engine.shutdown`.

If a package-removal UAC helper is being tested, note both `windows_engine` PIDs before terminating the UI and verify neither remains:

```powershell
Get-Process windows_engine -ErrorAction SilentlyContinue
```

### Gate 3: decline UAC

1. Open Apps and choose an approved removable package.
2. Confirm the in-app removal dialog.
3. Select **No** on the Windows UAC prompt.

Expected:

- The UI shows **Removal cancelled** and states that no removal step started.
- It does not remain on an elevation spinner.
- The engine stays **Ready**.
- The package remains in inventory and can be selected again.
- No restore point, package removal, deprovisioning, task, or service step is shown as completed.

## Host-side verification completed during development

- .NET source build completed with zero warnings and zero errors.
- Dart analysis completed with no issues.
- An engine launched with a live parent stayed running and accepted graceful shutdown.
- An engine launched with a missing parent exited immediately.
- A live engine exited within the test window after its parent process terminated; no child engine remained.

The visual crash-recovery and UAC-decline gates still require interactive VM execution because they depend on the Flutter window and the secure desktop UAC prompt.
