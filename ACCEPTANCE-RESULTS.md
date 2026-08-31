# T1-T7 Acceptance Results

Test date: 2026-08-11

`PASS` means the listed behavior was actually exercised. `BLOCKED` means the
current physical machine cannot safely or validly perform the document's test.

## Environment

- Windows 11 Home Single Language 25H2, build 26200, x64.
- Physical Lenovo 20VE; `HypervisorPresent: False`.
- Normal account `LENOVO\chand`, unelevated.
- NTFS volumes: C: 225.5 GB and D: 249.1 GB.
- Solitaire, Clipchamp, and Bing News are installed.

## T1 - Shell and IPC

Status: **PASS for automated gates; physical DPI observation remains manual.**

- Direct Dart analysis reported no issues; all five Flutter tests passed.
- Every page passed at logical 1280x720, 1024x576, and 854x480.
- The complete Windows Release bundle built successfully.
- NativeAOT advertised protocol 1.0 and 13 capabilities over stdio.
- Ten spawn/ready/hello/ping cycles measured 1268, 38, 41, 35, 55, 48,
  44, 46, 48, and 63 ms. The maximum was below 3000 ms.
- A Release UI probe reached Windows input-idle with its engine present in
  1941 ms.

Remaining: visually inspect the window at physical 100%, 125%, and 150% scale
and record the Engine details startup value.

## T2 - Scan and Visualization

Status: **PASS functionally; BLOCKED for the required 500 GB run/video.**

- A disposable NTFS tree produced progressive events and allocated sizes.
- `scan.children` obeyed a two-item bound, reported more pages, and supported
  six nested folder levels.
- Only the watched/root node identity crossed IPC; unrequested directories
  remained engine-only.
- Cancellation of a real C: scan emitted the terminal cancellation event.
- The Flutter treemap uses `CustomPainter` and passed its hit test.

Blocker: the only available volumes are 225.5 GB and 249.1 GB. The document
requires a realistic 500+ GB volume and a screen recording.

## T3 - Package Inventory

Status: **PASS.**

- Unelevated inventory returned 155 merged identities from 174 current-user
  registrations and 68 provisioned records.
- Provisioned data came from the read-only registry fallback and was reported
  as available.
- Every returned scope was `perUser`, `provisioned`, or `both`.
- The external catalog has 16 unique records with all required fields and the
  three approved removal targets.

## T4 - Complete Removal

Status: **PASS for pre-elevation safety; BLOCKED for the destructive gate.**

- An unsupported package returned `TARGET_NOT_ALLOWED` with
  `removalStarted: false` and no UAC prompt.
- The source contains all-user removal, online-image deprovisioning,
  reinstall-trigger disabling, and post-step verification.

Not executed: supported-package removal, post-removal queries, new-profile
creation/sign-in, and the required recording. This is a physical laptop, not a
disposable VM; that test would modify its Windows image.

## T5 - Restore Point

Status: **BLOCKED pending a disposable VM.**

The blocking prerequisite and failure classifications are implemented. The
normal account cannot query restore points, VSS is stopped/manual, and testing
disabled System Protection would change this physical machine. Neither the
required blocked path nor successful removal path was executed.

## T6 - Secure Delete

Status: **PASS for engine gates; UI drop and recovery-tool checks remain manual.**

- An exclusively locked disposable file was blocked.
- Restart Manager named `Windows PowerShell` and returned its PID.
- Lowercase confirmation did not start or alter the file.
- Exact `SHRED` completed three passes across primary and named NTFS streams.
- 319,545 bytes were overwritten and the disposable file was deleted.

Remaining: perform the visible Explorer drag/drop sequence and run a consumer
recovery check on conventional magnetic or virtual media.

## T7 - Failure Handling

Status: **PASS for engine lifecycle; visual recovery/UAC remain manual.**

- Graceful `engine.shutdown` returned and the engine exited.
- An engine given a missing parent exited with code 0.
- Forced termination of a Release UI probe left no Release engine process.
- Feature state survives navigation in the Flutter regression suite.

Remaining: visually observe recovery after killing the engine mid-scan and
decline the secure-desktop UAC prompt. UAC decline is unsafe to automate here:
accidental approval would begin T4/T5 mutation on the physical laptop.

## Repeatable commands

```powershell
cd D:\task\WindowsUtility\flutter_ui
dart analyze lib test
flutter test test\widget_test.dart --no-pub

cd D:\task\WindowsUtility
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\engine-acceptance.ps1
.\build.ps1 -Configuration release
```

The engine harness creates `.acceptance-temp`, securely deletes only its own
fixture, and removes the rest using repository-scoped cleanup validation.
