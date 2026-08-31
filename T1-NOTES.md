# T1 Shell and IPC Contract

## Requirement mapping

### Flutter Windows shell

- One resizable Windows desktop window, initially 1320 x 840.
- Windows runner manifest declares PerMonitorV2 awareness.
- Flutter renders every visible product surface.
- Flutter performs no filesystem enumeration, privileged operation, platform
  channel, custom C++ operation, or HTTP listening.
- The Flutter dependency list contains the SDK only; generated plugin lists are
  empty.

### Responsive scaling

The shell uses Flutter logical dimensions. Labelled navigation contracts to an
icon rail below 1080 logical pixels and becomes bottom navigation below 700
pixels. Page headings, package filters, empty/error states, and the Engine
details dialog use compact or scrollable arrangements at constrained width and
height.

Widget tests exercise every feature page at 1280 x 720, 1024 x 576, and
854 x 480, corresponding approximately to a 1280 x 720 physical surface at
100%, 125%, and 150%. The latest test run reported no Flutter exceptions.
Physical Windows display-scale observation remains part of final recording.

### Cold start

`EngineService.start` covers engine discovery, NativeAOT process spawn,
`engine.ready`, `protocol.hello`, capability validation, and `ping`. The elapsed
duration is shown in Engine details. Packaged builds resolve the standalone
engine beside the Flutter executable; development builds can use repository
outputs or `dotnet run`.

The latest ten-cycle NativeAOT spawn + ready + hello + ping benchmark measured
1268, 38, 41, 35, 55, 48, 44, 46, 48, and 63 ms. Maximum was 1268 ms and
average was 168.6 ms. A separate Release UI probe reached Windows input-idle
with its engine present in 1941 ms. Both remain below the 3000 ms requirement.

### Versioned contract

- Newline-delimited JSON-RPC 2.0 over child stdin/stdout.
- Requests contain `jsonrpc`, numeric `id`, stable `method`, and object
  `params`; responses contain matching `id` plus `result` or structured error.
- Notifications omit `id`.
- Protocol version is 1.0 and additive methods are advertised as capabilities.
- Flutter rejects a different major version or missing foundation capability.
- T2-T7 commands were added without changing the envelope.

### Lifecycle and privilege boundary

- Flutter and the normal engine launch unelevated.
- Only a confirmed package removal creates a one-operation `runas` helper.
- Flutter requests `engine.shutdown` during normal disposal.
- Every engine also monitors `--parent-pid`, preventing normal or elevated
  orphan processes after forced parent termination.
- The engine is headless and writes protocol JSON only to stdout.

## Acceptance evidence

- Direct Dart analysis: no issues.
- Five Flutter tests: passed.
- NativeAOT Release publish: passed.
- Windows Release bundle: passed.
- Protocol 1.0, 13 capabilities, ping, graceful shutdown: passed.
- Forced Release UI termination left no Release engine: passed.

See `ACCEPTANCE-RESULTS.md` for full commands, measurements, environment facts,
and the remaining physical display-scale observation.
