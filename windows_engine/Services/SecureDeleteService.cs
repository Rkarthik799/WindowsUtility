using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed class SecureDeleteService
{
    private const int PassCount = 3;
    private const int BufferSize = 1024 * 1024;
    private const int MaxSelectionFiles = 100;
    private static readonly TimeSpan SelectionLifetime = TimeSpan.FromMinutes(10);

    private readonly ConcurrentDictionary<string, SelectionSnapshot> _selections =
        new(StringComparer.Ordinal);

    public SecureDeleteInspectResponseDto Inspect(IReadOnlyList<string> paths)
    {
        PurgeExpiredSelections();
        List<string> normalized = paths
            .Where(path => !string.IsNullOrWhiteSpace(path))
            .Take(MaxSelectionFiles + 1)
            .Select(NormalizePath)
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        if (normalized.Count > MaxSelectionFiles)
        {
            throw new ArgumentException($"Select no more than {MaxSelectionFiles} files at once.");
        }

        var files = new List<SecureDeleteFileDto>();
        var snapshots = new List<FileSnapshot>();
        foreach (string path in normalized)
        {
            SecureDeleteFileDto file = InspectFile(path);
            files.Add(file);
            if (file.State == "ready")
            {
                snapshots.Add(new FileSnapshot(
                    file.Path,
                    file.SizeBytes,
                    file.LastWriteTimeUtc.UtcDateTime));
            }
        }

        bool canDelete = files.Count > 0 && files.All(file => file.State == "ready");
        string selectionId = Guid.NewGuid().ToString("N");
        DateTimeOffset expiresAt = DateTimeOffset.UtcNow.Add(SelectionLifetime);
        _selections[selectionId] = new SelectionSnapshot(
            selectionId,
            expiresAt,
            canDelete,
            snapshots);

        return new SecureDeleteInspectResponseDto
        {
            SelectionId = selectionId,
            ExpiresAtUtc = expiresAt,
            Passes = PassCount,
            TotalBytes = files.Sum(file => file.SizeBytes),
            CanDelete = canDelete,
            Files = files,
        };
    }

    public SecureDeleteResponseDto Start(
        string selectionId,
        string confirmation,
        Action<SecureDeleteProgressDto> reportProgress)
    {
        DateTimeOffset startedAt = DateTimeOffset.UtcNow;
        string operationId = Guid.NewGuid().ToString("N");

        if (!string.Equals(confirmation, "SHRED", StringComparison.Ordinal))
        {
            return NotStarted(
                operationId,
                "CONFIRMATION_REQUIRED",
                "Type SHRED in the confirmation dialog before secure deletion can start.",
                startedAt);
        }

        if (!_selections.TryRemove(selectionId, out SelectionSnapshot? selection) ||
            selection.ExpiresAtUtc <= DateTimeOffset.UtcNow)
        {
            return NotStarted(
                operationId,
                "SELECTION_EXPIRED",
                "The reviewed file selection expired. Drop the files again and review their current state.",
                startedAt);
        }

        if (!selection.CanDelete)
        {
            return NotStarted(
                operationId,
                "FILES_NOT_READY",
                "Every selected item must be an unlocked regular file before secure deletion can start.",
                startedAt);
        }

        var preflightResults = new List<SecureDeleteFileResultDto>();
        foreach (FileSnapshot snapshot in selection.Files)
        {
            SecureDeleteFileDto current = InspectFile(snapshot.Path);
            bool unchanged = current.State == "ready" &&
                             current.SizeBytes == snapshot.SizeBytes &&
                             current.LastWriteTimeUtc.UtcDateTime == snapshot.LastWriteTimeUtc;
            if (!unchanged)
            {
                preflightResults.Add(new SecureDeleteFileResultDto
                {
                    Path = current.Path,
                    Name = current.Name,
                    State = current.State == "locked" ? "locked" : "changed",
                    Message = current.State == "locked"
                        ? current.Message
                        : "The file changed after review. Secure deletion was blocked before overwriting began.",
                    SizeBytes = current.SizeBytes,
                    LockingProcesses = current.LockingProcesses,
                });
            }
        }

        if (preflightResults.Count > 0 || selection.Files.Count == 0)
        {
            return new SecureDeleteResponseDto
            {
                OperationId = operationId,
                Succeeded = false,
                Started = false,
                Outcome = "blocked",
                Message = preflightResults.Any(file => file.State == "locked")
                    ? "Secure deletion was blocked because one or more files are in use. Close the named applications and retry."
                    : "Secure deletion was blocked because the reviewed selection is no longer current.",
                FailureCode = preflightResults.Any(file => file.State == "locked")
                    ? "FILE_LOCKED"
                    : "SELECTION_CHANGED",
                Passes = PassCount,
                StartedAtUtc = startedAt,
                CompletedAtUtc = DateTimeOffset.UtcNow,
                Files = preflightResults,
            };
        }

        List<FileWork> work = selection.Files
            .Select(snapshot => new FileWork(snapshot, EnumerateStreams(snapshot.Path)))
            .ToList();
        long totalBytesToProcess = work.Sum(item =>
            item.Streams.Sum(stream => stream.Length) * PassCount);
        long bytesProcessed = 0;
        var results = new List<SecureDeleteFileResultDto>();

        for (int fileIndex = 0; fileIndex < work.Count; fileIndex++)
        {
            FileWork item = work[fileIndex];
            results.Add(DeleteFile(
                item,
                operationId,
                fileIndex,
                work.Count,
                totalBytesToProcess,
                ref bytesProcessed,
                reportProgress));
        }

        bool succeeded = results.All(result => result.State == "deleted");
        bool anyDeleted = results.Any(result => result.State == "deleted");
        return new SecureDeleteResponseDto
        {
            OperationId = operationId,
            Succeeded = succeeded,
            Started = true,
            Outcome = succeeded ? "succeeded" : anyDeleted ? "partialFailure" : "failed",
            Message = succeeded
                ? $"Securely deleted {results.Count} file(s) using {PassCount} overwrite passes."
                : "Some files could not be securely deleted. Review each result; locked files include the holding process.",
            FailureCode = succeeded ? null : "SECURE_DELETE_INCOMPLETE",
            Passes = PassCount,
            BytesOverwritten = bytesProcessed,
            StartedAtUtc = startedAt,
            CompletedAtUtc = DateTimeOffset.UtcNow,
            Files = results,
        };
    }

    private static SecureDeleteFileDto InspectFile(string path)
    {
        string name = Path.GetFileName(path);
        if (!OperatingSystem.IsWindows())
        {
            return Unavailable(path, name, "Secure deletion is only available on Windows.");
        }

        try
        {
            if (!File.Exists(path))
            {
                return Directory.Exists(path)
                    ? Unavailable(path, name, "Folders are not accepted. Drop individual files.", "unsupported")
                    : Unavailable(path, name, "The file no longer exists.");
            }

            FileAttributes attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReparsePoint) != 0)
            {
                return Unavailable(
                    path,
                    name,
                    "Links and reparse points are not followed. Drop the original file.",
                    "unsupported");
            }

            var info = new FileInfo(path);
            List<LockingProcessDto> lockingProcesses = TryOpenExclusively(path)
                ? []
                : RestartManagerService.GetLockingProcesses(path);
            if (lockingProcesses.Count > 0)
            {
                return new SecureDeleteFileDto
                {
                    Path = path,
                    Name = name,
                    SizeBytes = info.Length,
                    LastWriteTimeUtc = info.LastWriteTimeUtc,
                    State = "locked",
                    Message = $"In use by {FormatProcessNames(lockingProcesses)}.",
                    LockingProcesses = lockingProcesses,
                };
            }

            if (!TryOpenExclusively(path))
            {
                return new SecureDeleteFileDto
                {
                    Path = path,
                    Name = name,
                    SizeBytes = info.Length,
                    LastWriteTimeUtc = info.LastWriteTimeUtc,
                    State = "unavailable",
                    Message = "The file cannot be opened for exclusive writing. Check its permissions and close applications using it.",
                };
            }

            return new SecureDeleteFileDto
            {
                Path = path,
                Name = name,
                SizeBytes = info.Length,
                LastWriteTimeUtc = info.LastWriteTimeUtc,
                State = "ready",
                Message = "Ready for three-pass overwrite.",
            };
        }
        catch (Exception ex)
        {
            return Unavailable(path, name, Limit(ex.Message));
        }
    }

    private static SecureDeleteFileResultDto DeleteFile(
        FileWork work,
        string operationId,
        int fileIndex,
        int fileCount,
        long totalBytesToProcess,
        ref long bytesProcessed,
        Action<SecureDeleteProgressDto> reportProgress)
    {
        string currentPath = work.Snapshot.Path;
        int completedPasses = 0;
        try
        {
            FileAttributes attributes = File.GetAttributes(currentPath);
            if ((attributes & FileAttributes.ReadOnly) != 0)
            {
                File.SetAttributes(currentPath, attributes & ~FileAttributes.ReadOnly);
            }

            foreach (FileStreamTarget target in work.Streams)
            {
                using var stream = new FileStream(
                    target.Path,
                    FileMode.Open,
                    FileAccess.ReadWrite,
                    FileShare.None,
                    BufferSize,
                    FileOptions.SequentialScan | FileOptions.WriteThrough);
                byte[] buffer = new byte[BufferSize];
                DateTime lastReportUtc = DateTime.MinValue;
                for (int passIndex = 1; passIndex <= PassCount; passIndex++)
                {
                    stream.Position = 0;
                    long remaining = target.Length;
                    while (remaining > 0)
                    {
                        int writeCount = (int)Math.Min(buffer.Length, remaining);
                        if (passIndex == 2)
                        {
                            Array.Clear(buffer, 0, writeCount);
                        }
                        else
                        {
                            RandomNumberGenerator.Fill(buffer.AsSpan(0, writeCount));
                        }

                        stream.Write(buffer, 0, writeCount);
                        remaining -= writeCount;
                        bytesProcessed += writeCount;

                        DateTime now = DateTime.UtcNow;
                        if ((now - lastReportUtc).TotalMilliseconds >= 200 || remaining == 0)
                        {
                            reportProgress(new SecureDeleteProgressDto
                            {
                                OperationId = operationId,
                                Path = work.Snapshot.Path,
                                FileName = Path.GetFileName(work.Snapshot.Path),
                                FileIndex = fileIndex + 1,
                                FileCount = fileCount,
                                PassIndex = passIndex,
                                PassCount = PassCount,
                                BytesProcessed = bytesProcessed,
                                TotalBytesToProcess = totalBytesToProcess,
                                Progress = totalBytesToProcess == 0
                                    ? 0
                                    : Math.Clamp((double)bytesProcessed / totalBytesToProcess, 0, 1),
                                Phase = "overwriting",
                                Message = $"Pass {passIndex} of {PassCount} • {Path.GetFileName(work.Snapshot.Path)}",
                            });
                            lastReportUtc = now;
                        }
                    }

                    stream.Flush(flushToDisk: true);
                    if (target.IsPrimary)
                    {
                        completedPasses = passIndex;
                    }
                }

                if (target.IsPrimary)
                {
                    stream.SetLength(0);
                    stream.Flush(flushToDisk: true);
                }
            }

            string originalPath = currentPath;
            currentPath = RenameBeforeDelete(currentPath);
            try
            {
                File.Delete(currentPath);
            }
            catch
            {
                if (!currentPath.Equals(originalPath, StringComparison.OrdinalIgnoreCase) &&
                    File.Exists(currentPath) &&
                    !File.Exists(originalPath))
                {
                    try
                    {
                        File.Move(currentPath, originalPath);
                        currentPath = originalPath;
                    }
                    catch
                    {
                    }
                }

                throw;
            }
            reportProgress(new SecureDeleteProgressDto
            {
                OperationId = operationId,
                Path = work.Snapshot.Path,
                FileName = Path.GetFileName(work.Snapshot.Path),
                FileIndex = fileIndex + 1,
                FileCount = fileCount,
                PassIndex = PassCount,
                PassCount = PassCount,
                BytesProcessed = bytesProcessed,
                TotalBytesToProcess = totalBytesToProcess,
                Progress = fileIndex + 1 == fileCount ? 1 :
                    totalBytesToProcess == 0 ? 0 : (double)bytesProcessed / totalBytesToProcess,
                Phase = "deleted",
                Message = $"Securely deleted {Path.GetFileName(work.Snapshot.Path)}.",
            });
            return new SecureDeleteFileResultDto
            {
                Path = work.Snapshot.Path,
                Name = Path.GetFileName(work.Snapshot.Path),
                State = "deleted",
                Message = "Three overwrite passes completed, flushed to disk, and the file was deleted.",
                SizeBytes = work.Snapshot.SizeBytes,
                PassesCompleted = PassCount,
            };
        }
        catch (Exception ex)
        {
            List<LockingProcessDto> lockingProcesses =
                RestartManagerService.GetLockingProcesses(currentPath);
            bool locked = lockingProcesses.Count > 0;
            return new SecureDeleteFileResultDto
            {
                Path = work.Snapshot.Path,
                Name = Path.GetFileName(work.Snapshot.Path),
                State = locked ? "locked" : "failed",
                Message = locked
                    ? $"In use by {FormatProcessNames(lockingProcesses)}. Close the named application and retry."
                    : Limit(ex.Message),
                SizeBytes = work.Snapshot.SizeBytes,
                PassesCompleted = completedPasses,
                LockingProcesses = lockingProcesses,
            };
        }
    }

    private static string RenameBeforeDelete(string path)
    {
        string? directory = Path.GetDirectoryName(path);
        if (string.IsNullOrWhiteSpace(directory))
        {
            return path;
        }

        string current = path;
        for (int index = 0; index < 3; index++)
        {
            string next = Path.Combine(directory, $".{Guid.NewGuid():N}.wipe");
            File.Move(current, next);
            current = next;
        }

        return current;
    }

    private static List<FileStreamTarget> EnumerateStreams(string path)
    {
        var streams = new List<FileStreamTarget>();
        if (OperatingSystem.IsWindows())
        {
            Win32FindStreamData data;
            nint handle = FindFirstStreamW(path, 0, out data, 0);
            if (handle != new nint(-1))
            {
                try
                {
                    do
                    {
                        string streamName = data.StreamName ?? "";
                        if (!streamName.Equals("::$DATA", StringComparison.OrdinalIgnoreCase) &&
                            streamName.EndsWith(":$DATA", StringComparison.OrdinalIgnoreCase))
                        {
                            streams.Add(new FileStreamTarget(path + streamName, data.StreamSize, false));
                        }
                    }
                    while (FindNextStreamW(handle, out data));
                }
                finally
                {
                    FindClose(handle);
                }
            }
        }

        long primaryLength = new FileInfo(path).Length;
        streams.Add(new FileStreamTarget(path, primaryLength, true));
        return streams;
    }

    private static bool TryOpenExclusively(string path)
    {
        try
        {
            using var stream = new FileStream(
                path,
                FileMode.Open,
                FileAccess.ReadWrite,
                FileShare.None,
                1,
                FileOptions.None);
            return true;
        }
        catch
        {
            return false;
        }
    }

    private static SecureDeleteFileDto Unavailable(
        string path,
        string name,
        string message,
        string state = "unavailable")
    {
        return new SecureDeleteFileDto
        {
            Path = path,
            Name = name,
            State = state,
            Message = message,
        };
    }

    private static string NormalizePath(string path)
    {
        return Path.GetFullPath(path.Trim().Trim('"'));
    }

    private static string FormatProcessNames(IReadOnlyList<LockingProcessDto> processes)
    {
        return string.Join(
            ", ",
            processes.Select(process =>
                $"{(string.IsNullOrWhiteSpace(process.DisplayName) ? process.Name : process.DisplayName)} (PID {process.Pid})"));
    }

    private static string Limit(string message)
    {
        return message.Length <= 2000 ? message : message[..2000];
    }

    private static SecureDeleteResponseDto NotStarted(
        string operationId,
        string failureCode,
        string message,
        DateTimeOffset startedAt)
    {
        return new SecureDeleteResponseDto
        {
            OperationId = operationId,
            Succeeded = false,
            Started = false,
            Outcome = "blocked",
            Message = message,
            FailureCode = failureCode,
            StartedAtUtc = startedAt,
            CompletedAtUtc = DateTimeOffset.UtcNow,
        };
    }

    private void PurgeExpiredSelections()
    {
        DateTimeOffset now = DateTimeOffset.UtcNow;
        foreach ((string key, SelectionSnapshot value) in _selections)
        {
            if (value.ExpiresAtUtc <= now)
            {
                _selections.TryRemove(key, out _);
            }
        }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Win32FindStreamData
    {
        public long StreamSize;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 296)]
        public string? StreamName;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern nint FindFirstStreamW(
        string fileName,
        int infoLevel,
        out Win32FindStreamData data,
        int flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool FindNextStreamW(nint findStream, out Win32FindStreamData data);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool FindClose(nint findFile);

    private sealed record FileSnapshot(string Path, long SizeBytes, DateTime LastWriteTimeUtc);

    private sealed record SelectionSnapshot(
        string SelectionId,
        DateTimeOffset ExpiresAtUtc,
        bool CanDelete,
        List<FileSnapshot> Files);

    private sealed record FileStreamTarget(string Path, long Length, bool IsPrimary);

    private sealed record FileWork(FileSnapshot Snapshot, List<FileStreamTarget> Streams);
}
