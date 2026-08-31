# T6 Secure Delete

## Delivered behavior

The Shred section accepts files dragged from Windows File Explorer. A drop only stages and reviews files; it cannot start deletion. Every item is shown with its full path, size, and current state. Directories, reparse points, missing files, inaccessible files, and selections larger than 100 files are refused.

For a file that is in use, the engine asks Windows Restart Manager for the holding application or service. The UI shows its display name and PID and keeps the destructive action disabled. The item is never silently skipped.

Execution requires all of the following separate gates:

1. Drop one or more files and wait for the engine review.
2. Select **Review secure deletion**.
3. Read the permanent-deletion dialog and type the exact text `SHRED`.
4. Select **Shred permanently**.

The reviewed token is single-use and expires after ten minutes. Immediately before the first write, the engine rechecks the entire selection for file changes and locks. If any item changed or became locked, no item in that batch is overwritten.

## Overwrite operation

For every regular file, the engine enumerates its named NTFS data streams and processes them as well as the primary data stream. Each stream receives three full passes:

1. Cryptographically generated random bytes.
2. Zero bytes.
3. Cryptographically generated random bytes.

Every pass uses exclusive file access, write-through file options, and a flush-to-disk call. The primary stream is then truncated, the filename is randomized three times, and the file is deleted. Progress notifications include current file, current pass, and total bytes processed. If a later item fails, completed deletions remain complete and the response is explicitly marked as a partial failure.

## Architecture compliance

- Flutter owns all visible UI and only sends/receives JSON-RPC data.
- Flutter does not enumerate the filesystem or call Windows APIs.
- No Flutter platform channel, native plugin, or C++ code is used.
- The headless .NET engine owns OLE file-drop registration, Windows Restart Manager calls, file enumeration, overwrite, flush, rename, and deletion.
- The Explorer drop target runs on a dedicated STA engine thread with a Windows message pump, while dropped paths are forwarded through the existing stdio transport.
- T6 does not require elevation for files that the current user can modify.
- The engine remains NativeAOT-compatible and uses source-generated JSON serialization.

## Important storage limitation

The three-pass procedure is designed to defeat ordinary undelete and consumer recovery tools on conventional magnetic storage. It cannot guarantee erasure of old physical pages on SSD, NVMe, USB flash, thin-provisioned, compressed, encrypted, deduplicated, journaled, or copy-on-write storage because the device or filesystem can redirect writes or retain snapshots. For high-assurance disposal of flash media, use whole-device cryptographic erase or the device manufacturer's sanitize procedure.

## VM gate

Take a VM snapshot before testing. Never use personal or irreplaceable files.

### 1. Prepare an unlocked test file

In PowerShell inside the VM:

```powershell
$testFile = "$env:USERPROFILE\Desktop\T6-unlocked-test.txt"
1..1000 | ForEach-Object { "T6 disposable test line $_" } | Set-Content $testFile
Get-Item $testFile
```

Open Windows Utility, select **Shred**, and drag `T6-unlocked-test.txt` from File Explorer into the app. Confirm that it is shown as ready. Select **Review secure deletion**, verify that the final button is disabled, type `SHRED`, and then select **Shred permanently**. Confirm:

```powershell
Test-Path $testFile
```

Expected result: `False`, and the UI reports all three passes completed.

### 2. Verify the locked-file gate

Create and exclusively lock another disposable file:

```powershell
$lockedFile = "$env:USERPROFILE\Desktop\T6-locked-test.txt"
Set-Content $lockedFile "Disposable locked-file test"
$lock = [System.IO.File]::Open($lockedFile, 'Open', 'ReadWrite', 'None')
```

Keep that PowerShell window open and drag the file into Windows Utility. Expected result: the item is marked locked, PowerShell and its PID are displayed, and **Review secure deletion** remains disabled.

Release the lock, drop the file again, and complete the typed confirmation:

```powershell
$lock.Dispose()
```

### 3. Verify the confirmation gate

Drop a new disposable file and select **Review secure deletion**. Confirm that Cancel closes the dialog without altering the file, incorrect text leaves **Shred permanently** disabled, and only exact uppercase `SHRED` enables it.

### 4. Optional consumer-recovery check

After deleting a disposable test file on a virtual magnetic disk, run the chosen consumer recovery utility against the VM disk. The pass is that the original contents are not recoverable. Record the VM storage type, utility/version, and result. Do not claim the same result for SSD-backed storage because of the limitation above.
