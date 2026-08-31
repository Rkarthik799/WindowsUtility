# Windows Utility IPC Protocol

Protocol version: `1.0`

## Transport

Flutter owns the engine lifecycle and starts the headless `.NET NativeAOT` engine as a child process. Communication uses newline-delimited JSON-RPC 2.0 messages over standard input and standard output.

Flutter also supplies `--parent-pid <ui-pid>` when launching the normal engine. Each elevated helper receives the normal engine PID in the same way. The engine monitors that process independently of the JSON-RPC read loop, so a UI or parent-engine termination ends a helper even while it is blocked inside a synchronous operation.

The application must not open a listening socket. Localhost HTTP is not part of the protocol.

## Versioning

The protocol is versioned from the outset with `protocolVersion: "1.0"`.

Compatibility rules:

- Existing request and notification names are stable.
- New features are added by introducing new method names under the same namespace convention.
- New fields may be appended to result and notification payloads, but existing fields are not repurposed or removed within the `1.x` line.
- The engine advertises supported methods through `protocol.hello.capabilities`.
- Flutter accepts protocol major version `1`, ignores additive minor-version fields, and rejects a different major version with `PROTOCOL_MISMATCH`.
- Flutter verifies the foundation capabilities `protocol.hello`, `ping`, and `engine.shutdown` before declaring the engine ready.
- Spawn, `protocol.hello`, and `ping` share one three-second startup budget. The measured duration is displayed in the Engine panel.

## Process Roles

Flutter:

- Renders the complete user interface.
- Starts the unelevated engine process.
- Sends JSON-RPC requests.
- Tracks engine exit, malformed responses, stderr, and startup timeout.
- Sends `engine.shutdown` before closing.
- Treats a response as successful only when the matching result arrives; process exit completes all pending requests with `ENGINE_EXITED`.
- Discards operation state that belonged to the dead engine, presents operation-specific uncertainty, and allows a new handshake through **Restart engine**.

Engine:

- Runs headless.
- Writes only JSON messages to stdout.
- Performs native Windows work for future tasks.
- Exits when `engine.shutdown` completes.
- Watches its owning process and exits when that parent disappears, including while an operation is in progress.

Scan workflow:

- `scan.volumes` lists available Windows volumes.
- `scan.start` begins a scan for one selected volume.
- `scan.cancel` stops the active scan.
- `scan.children` returns bounded children for one node.
- The engine emits `scan.progress` and `scan.node.updated` notifications while the scan runs.
- The engine emits `scan.completed` or `scan.failed` when the scan ends.

Package workflow:

- `packages.list` returns installed AppX/MSIX packages with install-scope information.
- Package metadata and display labels are supplied by the Flutter UI from an external data file.
- When provisioned scope data is unavailable from the unelevated engine, the response reports that state explicitly so the UI can remain honest about coverage.
- `packages.remove` is accepted by the normal engine, which creates a private named pipe and launches a one-operation engine instance through UAC.
- The elevated instance emits `packages.remove.progress` data through that pipe and exits after returning a final result. The normal engine forwards progress to Flutter over stdio.
- A declined UAC prompt returns `outcome: "cancelled"`; none of the three removal steps has started in that case.
- After elevation, a fresh System Restore Point is a hard prerequisite. Restore failure returns `outcome: "blocked"` and `removalStarted: false`; no AppX mutation method is called.
- Restore creation reports its stage and elapsed seconds. Windows does not expose a trustworthy percentage, so the protocol does not fabricate one.

## Package Removal Notification

### `packages.remove.progress`

```json
{
  "jsonrpc": "2.0",
  "method": "packages.remove.progress",
  "params": {
    "packageKey": "Microsoft.MicrosoftSolitaireCollection",
    "phase": "running",
    "stepIndex": 1,
    "totalSteps": 4,
    "elapsedSeconds": 15,
    "message": "Windows is creating and verifying the restore point (15s elapsed). Removal has not started."
  }
}
```

## Request

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "protocol.hello",
  "params": {}
}
```

Rules:

- `id` is required for requests and is echoed exactly in the response.
- `method` is a stable command name.
- `params` is always an object, even when empty.
- One JSON object is sent per line.

## Success Response

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "result": {
    "protocolVersion": "1.0"
  }
}
```

## Error Response

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "error": {
    "code": "-32601",
    "message": "Unknown method 'example'.",
    "recoverable": true
  }
}
```

## Notification

The engine may send notifications without an `id`.

```json
{
  "jsonrpc": "2.0",
  "method": "engine.ready",
  "params": {
    "protocolVersion": "1.0",
    "engine": "Windows Utility Engine",
    "pid": 1234,
    "transport": "stdio-json-rpc"
  }
}
```

Notifications never require a response.

## Process Failure Semantics

- An EOF on engine stdout or a child-process exit is never interpreted as operation success.
- `ENGINE_EXITED` identifies requests interrupted before a result. The UI message distinguishes scan, inventory, package removal, file review, and secure deletion.
- Partial scan data is discarded because its engine-owned tree no longer exists.
- Interrupted package removal is reported as state-uncertain because already completed Windows mutations are not rolled back implicitly. Inventory is refreshed after reconnection.
- Interrupted secure deletion discards the single-use selection token. The UI tells the user that a file may have completed only part of its overwrite sequence and requires a fresh drop/review.
- After restart, the Shred screen registers a new OLE drop target against the new engine instance.
- UAC cancellation is a normal `cancelled` result, not an engine failure. The UI clears its busy state and leaves package inventory unchanged.

## Scan Notifications

### `scan.progress`

```json
{
  "jsonrpc": "2.0",
  "method": "scan.progress",
  "params": {
    "scanId": "c2d1c4f0d8c44f11a58db9a4512ef4a7",
    "rootPath": "C:\\",
    "directoriesProcessed": 42,
    "directoriesQueued": 11,
    "filesProcessed": 1265,
    "bytesScanned": 987654321,
    "approximateProgress": 0.79,
    "currentPath": "C:\\Users\\Example",
    "message": "Scanning C:\\Users\\Example"
  }
}
```

### `scan.node.updated`

```json
{
  "jsonrpc": "2.0",
  "method": "scan.node.updated",
  "params": {
    "scanId": "c2d1c4f0d8c44f11a58db9a4512ef4a7",
    "node": {
      "id": "C:\\Users",
      "parentId": "C:\\",
      "name": "Users",
      "path": "C:\\Users",
      "isDirectory": true,
      "childrenLoaded": true,
      "complete": false,
      "sizeBytes": 123456789,
      "fileCount": 531,
      "directoryCount": 18
    }
  }
}
```

### `scan.completed`

```json
{
  "jsonrpc": "2.0",
  "method": "scan.completed",
  "params": {
    "scanId": "c2d1c4f0d8c44f11a58db9a4512ef4a7",
    "rootPath": "C:\\",
    "totalBytes": 1234567890,
    "fileCount": 54321,
    "directoryCount": 6789,
    "durationMs": 91342
  }
}
```

### `scan.failed`

```json
{
  "jsonrpc": "2.0",
  "method": "scan.failed",
  "params": {
    "scanId": "c2d1c4f0d8c44f11a58db9a4512ef4a7",
    "message": "Scan was canceled.",
    "details": "The user canceled the active scan."
  }
}
```
