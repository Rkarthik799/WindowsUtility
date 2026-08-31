# Windows Utility Engine

Headless `.NET NativeAOT` engine for privileged and native Windows operations.

## Build

```powershell
dotnet publish -c Release
```

The Release configuration fixes the runtime to `win-x64` and enables self-contained NativeAOT, stripped symbols, invariant globalization, and reflection-free JSON serialization in the project file. These are build properties rather than optional packaging instructions.

The T1 engine binary is produced at:

```text
windows_engine\bin\Release\net10.0\win-x64\publish\windows_engine.exe
```

## Runtime Contract

- The engine has no user interface.
- The engine reads newline-delimited JSON-RPC requests from stdin.
- The engine writes only JSON messages to stdout.
- The engine exits after `engine.shutdown`.
- The Flutter process starts and owns the engine lifecycle.
- The engine serves `packages.list` unelevated for the Apps inventory screen. It reads current-user registrations plus the online provisioned image, with a read-only AppX registry fallback when the cmdlet exposes no records.
- Inventory responses identify the provisioned source and explicitly mark scope unavailable if neither read-only source succeeds.
- `packages.remove` starts a second engine instance through UAC, communicates over a private named pipe, and returns a four-stage verified result.
- The elevated removal transaction first creates and verifies a fresh System Restore Point. A failure returns a blocked result before any AppX mutation.
- The elevated helper exits immediately after its single package-removal operation.
- `secureDelete.dropTarget.enable` registers the Flutter window with Windows OLE on a dedicated message-pumping engine thread and emits dropped paths over JSON-RPC.
- `secureDelete.inspect` performs the non-mutating file/lock review; `secureDelete.start` requires its single-use token plus an exact `SHRED` confirmation.
- Secure deletion uses three overwrite-and-flush passes for primary and named NTFS data streams before truncation, randomized renaming, and deletion.
- Every UI-owned engine receives `--parent-pid`; a dedicated monitor exits the engine if its owner disappears, even while the JSON-RPC loop is blocked.
- The elevated package-removal helper receives the normal engine PID and applies the same no-orphan rule.
