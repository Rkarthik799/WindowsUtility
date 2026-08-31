# Windows Utility

Foundation build for the Windows desktop utility trial task.

## T1 Status

T1 shell and IPC are implemented:

- Flutter Windows desktop shell.
- Headless `.NET NativeAOT` engine.
- stdio JSON-RPC transport.
- Versioned protocol contract.
- Engine startup handshake and health check.
- A single three-second budget covering NativeAOT spawn, handshake, and health check, with the measured duration shown in the Engine panel.
- Major-version and required-capability validation before the UI declares the engine ready.
- Graceful shutdown command.
- UI states for connecting, ready, stopped, and error.
- Responsive shell behavior that moves Engine details into a modal at constrained logical widths, preserving workspace at 125% and 150% scaling.
- No localhost HTTP listener.
- No Flutter platform channels, native plugins, or privileged work.

## T3 Status

Package inventory is now implemented as a data-driven Apps section:

- Enumerates AppX/MSIX packages.
- Resolves per-user and provisioned system-image scope entirely unelevated, with a read-only AppX registry fallback when the online-image cmdlet returns no records.
- Uses an external Flutter metadata file and formal JSON Schema for display names, icons, and descriptions.
- Presents a list with expandable package details.
- See [`T3-NOTES.md`](T3-NOTES.md) and [`shared/schemas/package-catalog.schema.json`](shared/schemas/package-catalog.schema.json).

## T4 Status

Complete removal is implemented for the approved non-essential targets Solitaire, Clipchamp, and Bing News:

- Requests UAC only when removal is confirmed.
- Runs the mutation in a short-lived elevated engine instance.
- Removes registrations for all existing users.
- Deprovisions the package from the online Windows image.
- Finds, disables, and verifies package-specific scheduled tasks and services.
- Reports each step and any partial failure without claiming rollback.

## T5 Status

System Restore protection is now a blocking prerequisite for complete package removal:

- Creates and verifies a fresh restore point inside the elevated helper before mutation.
- Blocks removal completely when restore-point creation fails.
- Identifies disabled System Protection, VSS, access, verification, and timeout failures.
- Shows stage-based progress and elapsed time while Windows creates the point.
- Temporarily bypasses the documented 24-hour creation suppression and restores the prior setting.

## T6 Status

Secure Delete is implemented in the Shred section:

- Accepts file drops from Windows File Explorer without a Flutter native plugin or platform channel.
- Reviews every path before enabling any destructive action.
- Names locking processes and PIDs through Windows Restart Manager.
- Requires a separate review dialog and exact typed `SHRED` confirmation.
- Rechecks the complete selection immediately before writing.
- Overwrites primary and named NTFS data streams in three passes, flushes each pass, then truncates, renames, and deletes.
- Streams per-file and per-pass progress and reports all failures explicitly.

## T7 Status

Cross-process failure handling is implemented:

- Unexpected engine exits complete every pending request immediately with operation-specific guidance instead of waiting for a timeout.
- The UI discards dead-engine scan state and secure-delete tokens, clears busy controls, and offers an explicit engine restart.
- Reconnected sessions retain a dismissible interruption notice and automatically restore Explorer drag-and-drop.
- The engine independently watches its owning UI process; elevated helpers watch the normal engine, preventing orphaned engine instances even during synchronous work.
- Declining UAC returns `UAC_CANCELLED`, starts no removal step, and restores the package screen to an actionable state.

## Build

Build a complete Windows bundle, including the engine beside the Flutter
executable, from the repository root:

```powershell
.\build.ps1
```

Use `.\build.ps1 -Configuration debug` for a faster development bundle.

Or build the two projects manually.

Publish the engine:

```powershell
cd windows_engine
dotnet publish -c Release
```

Release defaults in the project file enforce `win-x64`, self-contained NativeAOT, stripped symbols, invariant globalization, and reflection-free JSON serialization.

Run the Flutter UI:

```powershell
cd ..\flutter_ui
flutter run -d windows
```

For packaged UI builds, copy:

```text
windows_engine\bin\Release\net10.0\win-x64\publish\windows_engine.exe
```

next to the Flutter application executable, or into an `engine` folder next to it.

## Protocol

The IPC contract is documented in:

- `shared\protocol\protocol.md`
- `shared\schemas\commands.md`

T1 requirement mapping, startup benchmark procedure, and DPI gates are in `T1-NOTES.md`.

Removal implementation and VM gate notes are in `T4-NOTES.md`.

Restore-point behavior and disabled-protection tests are in `T5-NOTES.md`.

Secure-delete design, limitations, and VM gate steps are in `T6-NOTES.md`.

Process-failure behavior and VM acceptance tests are in `T7-NOTES.md`.
