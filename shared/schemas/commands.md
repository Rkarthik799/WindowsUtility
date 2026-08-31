# Windows Utility IPC Commands

Protocol version: `1.0`

## Compatibility Rules

- The command set is additive within the `1.x` line.
- Existing method names and field names stay stable.
- New methods are introduced under the same namespace pattern and added to `capabilities`.
- Requests keep using a top-level `params` object, even when empty, so new optional fields can be added without changing the envelope.

## Implemented Commands

### `protocol.hello`

Startup handshake used by Flutter immediately after the engine process starts.

Request:

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "protocol.hello",
  "params": {}
}
```

Response:

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "result": {
    "protocolVersion": "1.0",
    "engine": {
      "name": "Windows Utility Engine",
      "version": "1.0.0",
      "pid": 1234,
      "elevated": false,
      "transport": "stdio-json-rpc"
    },
    "capabilities": [
      "protocol.hello",
      "ping",
      "engine.shutdown",
      "packages.list",
      "packages.remove",
      "scan.volumes",
      "scan.start",
      "scan.cancel",
      "scan.children",
      "secureDelete.dropTarget.enable",
      "secureDelete.dropTarget.disable",
      "secureDelete.inspect",
      "secureDelete.start"
    ]
  }
}
```

### `ping`

Health check used to verify the engine is responsive.

Request:

```json
{
  "jsonrpc": "2.0",
  "id": 2,
  "method": "ping",
  "params": {}
}
```

Response:

```json
{
  "jsonrpc": "2.0",
  "id": 2,
  "result": {
    "message": "pong",
    "protocolVersion": "1.0",
    "engine": "Windows Utility Engine",
    "pid": 1234
  }
}
```

### `engine.shutdown`

Graceful engine termination command sent by Flutter before closing.

Request:

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "method": "engine.shutdown",
  "params": {}
}
```

Response:

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "result": {
    "accepted": true
  }
}
```

### `packages.list`

Enumerates installed AppX/MSIX packages and returns their install scope.

The engine queries current-user registrations and provisioned scope
unelevated. It tries the online-image cmdlet first and uses the read-only AppX
all-user registry store when that command exposes no records. The response
reports the chosen `provisionedSource`. If neither source is available,
current-user packages are still returned while `provisionedAvailable` is
`false` and `provisionedError` explains that system scope is incomplete.

Request:

```json
{
  "jsonrpc": "2.0",
  "id": 4,
  "method": "packages.list",
  "params": {}
}
```

Response:

```json
{
  "jsonrpc": "2.0",
  "id": 4,
  "result": {
    "packages": [
      {
        "packageKey": "Microsoft.WindowsCalculator",
        "name": "Microsoft.WindowsCalculator",
        "packageFullName": "Microsoft.WindowsCalculator_11.2501.0.0_x64__8wekyb3d8bbwe",
        "packageFamilyName": "Microsoft.WindowsCalculator_8wekyb3d8bbwe",
        "publisher": "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US",
        "version": "11.2501.0.0",
        "installLocation": "C:\\Program Files\\WindowsApps\\Microsoft.WindowsCalculator_11.2501.0.0_x64__8wekyb3d8bbwe",
        "installedForCurrentUser": true,
        "provisioned": true,
        "scope": "both"
      }
    ],
    "currentUserPackageCount": 1,
    "provisionedPackageCount": 1,
    "provisionedAvailable": true,
    "provisionedSource": "onlineImage",
    "provisionedError": null
  }
}
```

## Additional Implemented Commands

These commands were added without changing the original envelope or compatibility rules, demonstrating that the versioned namespace can grow additively.

| Command | Description | Task |
| --- | --- | --- |
| `scan.volumes` | List available scan volumes | T2 |
| `scan.start` | Start disk scan | T2 |
| `scan.cancel` | Cancel running scan | T2 |
| `scan.children` | Retrieve bounded folder children | T2 |

### `packages.remove`

Requests complete removal of one allowlisted, non-essential AppX/MSIX package. The normal engine remains unelevated; it starts a short-lived elevated engine only after this request.

Request:

```json
{
  "jsonrpc": "2.0",
  "id": 5,
  "method": "packages.remove",
  "params": {
    "packageKey": "Microsoft.MicrosoftSolitaireCollection"
  }
}
```

Successful response:

```json
{
  "jsonrpc": "2.0",
  "id": 5,
  "result": {
    "packageKey": "Microsoft.MicrosoftSolitaireCollection",
    "succeeded": true,
    "cancelled": false,
    "partialFailure": false,
    "elevated": true,
    "removalStarted": true,
    "outcome": "succeeded",
    "message": "The package was removed for existing and future users, and reinstall triggers were verified.",
    "failureCode": null,
    "recoveryGuidance": null,
    "steps": [
      {
        "key": "restorePoint",
        "title": "Create System Restore Point",
        "state": "succeeded",
        "message": "A fresh System Restore Point was created and verified.",
        "affectedItems": 1,
        "details": ["Verified sequence number: 42"]
      }
    ]
  }
}
```

`outcome` is one of `succeeded`, `partialFailure`, `failed`, `blocked`, or `cancelled`. `blocked` with `removalStarted: false` means restore-point creation failed and no package changes began. Completed steps are not described as rolled back when a later step fails. The caller should refresh inventory when `removalStarted` is true.

### `secureDelete.dropTarget.enable`

Registers the Flutter top-level window as an Explorer file-drop target. The headless engine owns the Windows OLE registration and forwards only dropped paths over IPC.

```json
{
  "jsonrpc": "2.0",
  "id": 20,
  "method": "secureDelete.dropTarget.enable",
  "params": { "uiPid": 4321 }
}
```

The matching `secureDelete.dropTarget.disable` request has an empty `params` object. A successful enable response contains `enabled: true`. A file drop produces a `secureDelete.filesDropped` notification whose `params.paths` is an array of full file paths.

### `secureDelete.inspect`

Stages and inspects up to 100 dropped file paths. This command does not alter any file. Directories and reparse points are rejected. Locked items include the holding process display name and PID when Windows Restart Manager reports them.

```json
{
  "jsonrpc": "2.0",
  "id": 21,
  "method": "secureDelete.inspect",
  "params": { "paths": ["C:\\Users\\Example\\Desktop\\private.txt"] }
}
```

The response contains a single-use `selectionId`, a ten-minute expiry, `canDelete`, `totalBytes`, and per-file states. Execution is blocked unless every file in the reviewed selection is `ready`.

### `secureDelete.start`

Starts the destructive operation only for a live reviewed selection and an exact, case-sensitive `SHRED` confirmation value.

```json
{
  "jsonrpc": "2.0",
  "id": 22,
  "method": "secureDelete.start",
  "params": {
    "selectionId": "single-use-selection-token",
    "confirmation": "SHRED"
  }
}
```

Before writing, the engine rechecks every file for locks and changes. It then overwrites the primary data stream and named NTFS data streams with random data, zeroes, and random data, flushing each pass to disk. `secureDelete.progress` notifications report file, pass, byte counts, phase, and overall progress. The final response distinguishes `succeeded`, `partialFailure`, `failed`, and `blocked` outcomes and never silently omits a selected file.
