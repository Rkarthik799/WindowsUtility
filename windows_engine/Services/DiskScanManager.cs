using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed class DiskScanManager
{
    private readonly Action<string, object?> _notify;
    private readonly ConcurrentDictionary<string, ScanSession> _sessions = new(StringComparer.OrdinalIgnoreCase);
    private readonly object _gate = new();

    public DiskScanManager(Action<string, object?> notify)
    {
        _notify = notify;
    }

    public IReadOnlyList<VolumeSnapshot> ListVolumes()
    {
        return DriveInfo.GetDrives()
            .Where(drive => drive.DriveType is DriveType.Fixed or DriveType.Removable or DriveType.Network)
            .Select(drive => new VolumeSnapshot
            {
                RootPath = NormalizeDirectoryPath(drive.Name),
                Label = string.IsNullOrWhiteSpace(drive.VolumeLabel) ? drive.Name : drive.VolumeLabel,
                DriveType = drive.DriveType.ToString(),
                Ready = drive.IsReady,
                TotalBytes = TryRead(() => drive.TotalSize),
                FreeBytes = TryRead(() => drive.AvailableFreeSpace),
            })
            .OrderBy(snapshot => snapshot.RootPath, StringComparer.OrdinalIgnoreCase)
            .ToArray();
    }

    public ScanStartResult StartScan(string rootPath)
    {
        string normalizedRootPath = NormalizeDirectoryPath(rootPath);

        if (!Directory.Exists(normalizedRootPath))
        {
            throw new InvalidOperationException($"Volume '{normalizedRootPath}' does not exist.");
        }

        lock (_gate)
        {
            ScanSession? activeSession = _sessions.Values.FirstOrDefault(session => !session.IsFinished);
            if (activeSession is not null)
            {
                throw new InvalidOperationException("A scan is already running.");
            }

            string scanId = Guid.NewGuid().ToString("N");
            var rootNode = new ScanNode(
                id: normalizedRootPath,
                parentId: null,
                name: GetDisplayName(normalizedRootPath),
                path: normalizedRootPath,
                isDirectory: true);

            var session = new ScanSession(scanId, normalizedRootPath, rootNode);
            _sessions[scanId] = session;
            session.Nodes[rootNode.Id] = rootNode;
            session.PendingDirectories.Enqueue(rootNode.Id);
            rootNode.ChildrenLoaded = false;

            _ = Task.Run(() => ExecuteScanAsync(session));

            return new ScanStartResult
            {
                ScanId = scanId,
                RootPath = normalizedRootPath,
                RootNode = rootNode.ToDto(),
            };
        }
    }

    public ScanCancelResult Cancel(string scanId)
    {
        if (!_sessions.TryGetValue(scanId, out ScanSession? session))
        {
            return new ScanCancelResult
            {
                ScanId = scanId,
                Accepted = false,
            };
        }

        if (session.IsFinished)
        {
            return new ScanCancelResult
            {
                ScanId = scanId,
                Accepted = false,
            };
        }

        session.Cancellation.Cancel();
        return new ScanCancelResult
        {
            ScanId = scanId,
            Accepted = true,
        };
    }

    public ScanChildrenResult GetChildren(string scanId, string nodeId, int offset, int limit)
    {
        if (!_sessions.TryGetValue(scanId, out ScanSession? session))
        {
            throw new InvalidOperationException($"Unknown scan '{scanId}'.");
        }

        if (!session.Nodes.TryGetValue(NormalizeDirectoryPath(nodeId), out ScanNode? node))
        {
            throw new InvalidOperationException($"Unknown node '{nodeId}'.");
        }

        List<ScanNodeDto> children;
        lock (session.SyncRoot)
        {
            children = node.ChildIds
                .Select(childId => session.Nodes[childId].ToDto())
                .OrderByDescending(child => child.SizeBytes)
                .ThenByDescending(child => child.IsDirectory)
                .ThenBy(child => child.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        int safeOffset = Math.Max(0, offset);
        int safeLimit = Math.Clamp(limit, 1, 200);
        int totalChildren = children.Count;
        List<ScanNodeDto> page = children.Skip(safeOffset).Take(safeLimit).ToList();

        lock (session.SyncRoot)
        {
            session.WatchedNodeIds.Add(node.Id);
            foreach (ScanNodeDto visibleChild in page)
            {
                session.WatchedNodeIds.Add(visibleChild.Id);
            }
        }

        return new ScanChildrenResult
        {
            ScanId = scanId,
            NodeId = node.Id,
            Complete = node.ChildrenLoaded && node.PendingChildDirectories == 0,
            Offset = safeOffset,
            Limit = safeLimit,
            TotalChildren = totalChildren,
            HasMore = safeOffset + page.Count < totalChildren,
            Children = page,
        };
    }

    private async Task ExecuteScanAsync(ScanSession session)
    {
        try
        {
            while (session.PendingDirectories.Count > 0)
            {
                session.Cancellation.Token.ThrowIfCancellationRequested();

                string nodeId;
                lock (session.SyncRoot)
                {
                    if (session.PendingDirectories.Count == 0)
                    {
                        break;
                    }

                    nodeId = session.PendingDirectories.Dequeue();
                    session.DirectoriesProcessed++;
                    session.CurrentPath = session.Nodes[nodeId].Path;
                }

                ScanNode node = session.Nodes[nodeId];
                await ScanDirectoryAsync(session, node).ConfigureAwait(false);

                lock (session.SyncRoot)
                {
                    node.ChildrenLoaded = true;
                    if (node.PendingChildDirectories == 0)
                    {
                        CompleteDirectory(session, node);
                    }
                }

                FlushDirtyNodes(session, force: true);
                EmitProgress(session, node.Path);
            }

            session.Completed = true;
            FlushDirtyNodes(session, force: true);
            _notify(
                "scan.completed",
                new ScanCompletedNotificationDto
                {
                    ScanId = session.ScanId,
                    RootPath = session.RootPath,
                    TotalBytes = session.RootNode.SizeBytes,
                    FileCount = session.RootNode.FileCount,
                    DirectoryCount = session.RootNode.DirectoryCount,
                    DurationMs = session.Stopwatch.ElapsedMilliseconds,
                });
        }
        catch (OperationCanceledException)
        {
            session.Completed = true;
            _notify(
                "scan.failed",
                new ScanFailedNotificationDto
                {
                    ScanId = session.ScanId,
                    Message = "Scan was canceled.",
                    Details = "The user canceled the active scan.",
                });
        }
        catch (Exception ex)
        {
            session.Completed = true;
            _notify(
                "scan.failed",
                new ScanFailedNotificationDto
                {
                    ScanId = session.ScanId,
                    Message = "Scan failed.",
                    Details = ex.Message,
                });
        }
    }

    private async Task ScanDirectoryAsync(ScanSession session, ScanNode node)
    {
        IEnumerable<string> entries;
        try
        {
            entries = Directory.EnumerateFileSystemEntries(
                node.Path,
                "*",
                new EnumerationOptions
                {
                    IgnoreInaccessible = true,
                    RecurseSubdirectories = false,
                    AttributesToSkip = FileAttributes.ReparsePoint,
                });
        }
        catch
        {
            return;
        }

        foreach (string entry in entries)
        {
            session.Cancellation.Token.ThrowIfCancellationRequested();

            FileAttributes attributes;
            try
            {
                attributes = File.GetAttributes(entry);
            }
            catch
            {
                continue;
            }

            if (attributes.HasFlag(FileAttributes.ReparsePoint))
            {
                continue;
            }

            if (attributes.HasFlag(FileAttributes.Directory))
            {
                string normalizedEntryPath = NormalizeDirectoryPath(entry);
                string childName = Path.GetFileName(Path.TrimEndingDirectorySeparator(normalizedEntryPath));
                var childNode = new ScanNode(
                    id: normalizedEntryPath,
                    parentId: node.Id,
                    name: string.IsNullOrWhiteSpace(childName) ? normalizedEntryPath : childName,
                    path: normalizedEntryPath,
                    isDirectory: true);

                lock (session.SyncRoot)
                {
                    if (!session.Nodes.ContainsKey(childNode.Id))
                    {
                        session.Nodes[childNode.Id] = childNode;
                        node.ChildIds.Add(childNode.Id);
                        IncrementDirectoryCounts(session, node.Id, 1);
                        IncrementPendingDirectories(session, node.Id, 1);
                        session.PendingDirectories.Enqueue(childNode.Id);
                        MarkAncestorsDirty(session, node.Id);
                    }
                }
            }
            else
            {
                long allocationBytes = GetAllocationBytes(entry);
                string fileName = Path.GetFileName(entry);
                string fileId = NormalizeFilePath(entry);
                var childNode = new ScanNode(
                    id: fileId,
                    parentId: node.Id,
                    name: string.IsNullOrWhiteSpace(fileName) ? fileId : fileName,
                    path: fileId,
                    isDirectory: false)
                {
                    ChildrenLoaded = true,
                    Complete = true,
                    SizeBytes = allocationBytes,
                    FileCount = 1,
                };

                lock (session.SyncRoot)
                {
                    if (!session.Nodes.ContainsKey(childNode.Id))
                    {
                        session.Nodes[childNode.Id] = childNode;
                        node.ChildIds.Add(childNode.Id);
                        IncrementSizeAndFileCounts(session, node.Id, allocationBytes);
                        MarkAncestorsDirty(session, node.Id);
                    }
                }
            }

            TouchSession(session);

            if (ShouldFlush(session))
            {
                FlushDirtyNodes(session, force: false);
                EmitProgress(session, node.Path);
            }
        }
    }

    private void IncrementSizeAndFileCounts(ScanSession session, string nodeId, long sizeBytes)
    {
        for (string? currentId = nodeId; currentId is not null; )
        {
            ScanNode currentNode = session.Nodes[currentId];
            currentNode.SizeBytes += sizeBytes;
            currentNode.FileCount += 1;
            currentId = currentNode.ParentId;
        }

        session.FilesProcessed++;
        session.BytesScanned += sizeBytes;
    }

    private void IncrementDirectoryCounts(ScanSession session, string nodeId, int increment)
    {
        for (string? currentId = nodeId; currentId is not null; )
        {
            ScanNode currentNode = session.Nodes[currentId];
            currentNode.DirectoryCount += increment;
            currentId = currentNode.ParentId;
        }
    }

    private void IncrementPendingDirectories(ScanSession session, string nodeId, int increment)
    {
        for (string? currentId = nodeId; currentId is not null; )
        {
            ScanNode currentNode = session.Nodes[currentId];
            currentNode.PendingChildDirectories += increment;
            currentId = currentNode.ParentId;
        }
    }

    private void DecrementPendingDirectories(ScanSession session, string nodeId)
    {
        for (string? currentId = nodeId; currentId is not null; )
        {
            ScanNode currentNode = session.Nodes[currentId];
            currentNode.PendingChildDirectories = Math.Max(0, currentNode.PendingChildDirectories - 1);
            currentId = currentNode.ParentId;
        }
    }

    private void CompleteDirectory(ScanSession session, ScanNode node)
    {
        if (node.Complete)
        {
            return;
        }

        node.Complete = true;
        MarkAncestorsDirty(session, node.Id);

        if (node.ParentId is not null)
        {
            DecrementPendingDirectories(session, node.ParentId);
            if (session.Nodes.TryGetValue(node.ParentId, out ScanNode? parent) &&
                parent.ChildrenLoaded &&
                parent.PendingChildDirectories == 0)
            {
                CompleteDirectory(session, parent);
            }
        }
    }

    private void MarkAncestorsDirty(ScanSession session, string nodeId)
    {
        for (string? currentId = nodeId; currentId is not null; )
        {
            session.DirtyNodeIds.Add(currentId);
            currentId = session.Nodes[currentId].ParentId;
        }
    }

    private void FlushDirtyNodes(ScanSession session, bool force)
    {
        if (!force && !ShouldFlush(session))
        {
            return;
        }

        if (session.DirtyNodeIds.Count == 0)
        {
            return;
        }

        List<string> nodeIds = [];
        lock (session.SyncRoot)
        {
            nodeIds.AddRange(session.DirtyNodeIds.Where(session.WatchedNodeIds.Contains));
            session.DirtyNodeIds.Clear();
            session.FlushCounter = 0;
            session.LastFlushUtc = DateTime.UtcNow;
        }

        foreach (string nodeId in nodeIds.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            if (!session.Nodes.TryGetValue(nodeId, out ScanNode? node))
            {
                continue;
            }

            _notify(
                "scan.node.updated",
                new ScanNodeUpdatedNotificationDto
                {
                    ScanId = session.ScanId,
                    Node = node.ToDto(),
                });
        }
    }

    private void EmitProgress(ScanSession session, string currentPath)
    {
        double approximateProgress = GetApproximateProgress(session);

        lock (session.SyncRoot)
        {
            if (approximateProgress < session.ReportedProgress)
            {
                approximateProgress = session.ReportedProgress;
            }
            else
            {
                session.ReportedProgress = approximateProgress;
            }
        }

        _notify(
            "scan.progress",
            new ScanProgressNotificationDto
            {
                ScanId = session.ScanId,
                RootPath = session.RootPath,
                DirectoriesProcessed = session.DirectoriesProcessed,
                DirectoriesQueued = session.PendingDirectories.Count,
                FilesProcessed = session.FilesProcessed,
                BytesScanned = session.BytesScanned,
                ApproximateProgress = approximateProgress,
                CurrentPath = currentPath,
                Message = $"Scanning {currentPath}",
            });
    }

    private static double GetApproximateProgress(ScanSession session)
    {
        int queued = session.PendingDirectories.Count;
        int processed = session.DirectoriesProcessed;
        int denominator = Math.Max(1, processed + queued);
        return Math.Clamp((double)processed / denominator, 0d, 0.999d);
    }

    private bool ShouldFlush(ScanSession session)
    {
        lock (session.SyncRoot)
        {
            return session.FlushCounter >= 100 || session.LastFlushUtc.ElapsedMillisecondsSince() >= 150;
        }
    }

    private void TouchSession(ScanSession session)
    {
        lock (session.SyncRoot)
        {
            session.FlushCounter++;
        }
    }

    private static string NormalizeDirectoryPath(string path)
    {
        string fullPath = Path.GetFullPath(path);
        return Path.TrimEndingDirectorySeparator(fullPath);
    }

    private static string NormalizeFilePath(string path)
    {
        return Path.GetFullPath(path);
    }

    private static string GetDisplayName(string path)
    {
        try
        {
            var drive = new DriveInfo(Path.GetPathRoot(path) ?? path);
            return string.IsNullOrWhiteSpace(drive.VolumeLabel) ? path : drive.VolumeLabel;
        }
        catch
        {
            return path;
        }
    }

    private static long TryRead(Func<long> reader)
    {
        try
        {
            return reader();
        }
        catch
        {
            return 0;
        }
    }

    private static long GetAllocationBytes(string filePath)
    {
        try
        {
            uint high;
            uint low = GetCompressedFileSize(filePath, out high);
            int lastError = Marshal.GetLastWin32Error();

            if (low == uint.MaxValue && lastError != 0)
            {
                return new FileInfo(filePath).Length;
            }

            return ((long)high << 32) | low;
        }
        catch
        {
            try
            {
                return new FileInfo(filePath).Length;
            }
            catch
            {
                return 0;
            }
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetCompressedFileSize(
        string lpFileName,
        out uint lpFileSizeHigh);

    private sealed class ScanSession
    {
        public ScanSession(string scanId, string rootPath, ScanNode rootNode)
        {
            ScanId = scanId;
            RootPath = rootPath;
            RootNode = rootNode;
            WatchedNodeIds.Add(rootNode.Id);
        }

        public string ScanId { get; }

        public string RootPath { get; }

        public ScanNode RootNode { get; }

        public CancellationTokenSource Cancellation { get; } = new();

        public Stopwatch Stopwatch { get; } = Stopwatch.StartNew();

        public Dictionary<string, ScanNode> Nodes { get; } = new(StringComparer.OrdinalIgnoreCase);

        public Queue<string> PendingDirectories { get; } = new();

        public HashSet<string> DirtyNodeIds { get; } = new(StringComparer.OrdinalIgnoreCase);

        public HashSet<string> WatchedNodeIds { get; } = new(StringComparer.OrdinalIgnoreCase);

        public object SyncRoot { get; } = new();

        public DateTime LastFlushUtc { get; set; } = DateTime.UtcNow;

        public int FlushCounter { get; set; }

        public int DirectoriesProcessed { get; set; }

        public int FilesProcessed { get; set; }

        public long BytesScanned { get; set; }

        public bool Completed { get; set; }

        public bool IsFinished => Completed || Cancellation.IsCancellationRequested;

        public string CurrentPath { get; set; } = "";

        public double ReportedProgress { get; set; }
    }

    private sealed class ScanNode
    {
        public ScanNode(string id, string? parentId, string name, string path, bool isDirectory)
        {
            Id = id;
            ParentId = parentId;
            Name = name;
            Path = path;
            IsDirectory = isDirectory;
        }

        public string Id { get; }

        public string? ParentId { get; }

        public string Name { get; }

        public string Path { get; }

        public bool IsDirectory { get; }

        public bool ChildrenLoaded { get; set; }

        public bool Complete { get; set; }

        public long SizeBytes { get; set; }

        public int FileCount { get; set; }

        public int DirectoryCount { get; set; }

        public int PendingChildDirectories { get; set; }

        public List<string> ChildIds { get; } = [];

        public ScanNodeDto ToDto()
        {
            return new ScanNodeDto
            {
                Id = Id,
                ParentId = ParentId,
                Name = Name,
                Path = Path,
                IsDirectory = IsDirectory,
                ChildrenLoaded = ChildrenLoaded,
                Complete = Complete,
                SizeBytes = SizeBytes,
                FileCount = FileCount,
                DirectoryCount = DirectoryCount,
                ChildCount = ChildIds.Count,
            };
        }
    }
}

internal static class DateTimeExtensions
{
    public static long ElapsedMillisecondsSince(this DateTime value)
    {
        return (long)(DateTime.UtcNow - value).TotalMilliseconds;
    }
}
