# T2 Notes

## Elevation Decision

The scan runs unelevated.

I chose standard directory enumeration plus file allocation queries instead of direct MFT traversal. The document allows either resolution for the unelevated scan requirement conflict, and this approach keeps the UI process unelevated and avoids a startup elevation prompt.

## Scan Strategy

- The engine holds the full tree internally for the active scan.
- Flutter never receives the full tree in one payload.
- `scan.children` pages one node at a time with an offset and limit.
- `scan.node.updated` and `scan.progress` notifications stream while the scan runs.
- Node-update notifications are limited to the root plus nodes explicitly returned by a bounded `scan.children` page. Unrequested directories remain engine-only, preventing a large scan from leaking its directory tree across IPC.
- The tree becomes visible progressively as the engine discovers more nodes.

## Allocation Size

On-disk allocation is computed from Windows file allocation data rather than raw file length, so the treemap reflects disk usage more closely than plain byte size.

## Cancellation

Cancellation uses a real cancellation token inside the engine. The work stops rather than being hidden in the UI.
