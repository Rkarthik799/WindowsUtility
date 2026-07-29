# Windows Utility IPC Commands

## Protocol Version

v1.0

---

## Supported Commands

### ping

Checks whether the native engine is running.

### Request

```json
{
  "id": 1,
  "method": "ping",
  "params": {}
}
```

### Response

```json
{
  "id": 1,
  "result": {
    "message": "pong"
  }
}
```

---

## Future Commands

The following commands are reserved for future tasks.

| Command | Description | Task |
|---------|-------------|------|
| scan.start | Start disk scan | T2 |
| scan.cancel | Cancel running scan | T2 |
| scan.children | Retrieve folder contents | T2 |
| packages.list | List installed applications | T3 |
| packages.remove | Uninstall selected package | T4 |
| restore.create | Create Windows Restore Point | T5 |
| secureDelete.start | Securely delete files | T6 |
| engine.shutdown | Gracefully terminate engine | Internal |

---

## Notes

- All commands use JSON messages.
- Every request contains a unique `id`.
- Every response returns either `result` or `error`.
- Flutter manages the engine lifecycle.
- The .NET engine performs all Windows-specific operations.