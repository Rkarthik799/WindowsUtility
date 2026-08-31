namespace WindowsEngine.Models;

public sealed class VolumeSnapshot
{
    public string RootPath { get; init; } = "";

    public string Label { get; init; } = "";

    public string DriveType { get; init; } = "";

    public bool Ready { get; init; }

    public long? TotalBytes { get; init; }

    public long? FreeBytes { get; init; }
}

public sealed class ScanNodeDto
{
    public string Id { get; init; } = "";

    public string? ParentId { get; init; }

    public string Name { get; init; } = "";

    public string Path { get; init; } = "";

    public bool IsDirectory { get; init; }

    public bool ChildrenLoaded { get; init; }

    public bool Complete { get; init; }

    public long SizeBytes { get; init; }

    public int FileCount { get; init; }

    public int DirectoryCount { get; init; }

    public int ChildCount { get; init; }
}

public sealed class ScanProgressDto
{
    public string ScanId { get; init; } = "";

    public string RootPath { get; init; } = "";

    public int DirectoriesProcessed { get; init; }

    public int DirectoriesQueued { get; init; }

    public int FilesProcessed { get; init; }

    public long BytesScanned { get; init; }

    public double ApproximateProgress { get; init; }

    public string CurrentPath { get; init; } = "";

    public string Message { get; init; } = "";
}

public sealed class ScanStartResult
{
    public string ScanId { get; init; } = "";

    public string RootPath { get; init; } = "";

    public ScanNodeDto RootNode { get; init; } = new();
}

public sealed class ScanChildrenResult
{
    public string ScanId { get; init; } = "";

    public string NodeId { get; init; } = "";

    public bool Complete { get; init; }

    public int Offset { get; init; }

    public int Limit { get; init; }

    public int TotalChildren { get; init; }

    public bool HasMore { get; init; }

    public IReadOnlyList<ScanNodeDto> Children { get; init; } = [];
}

public sealed class ScanCancelResult
{
    public string ScanId { get; init; } = "";

    public bool Accepted { get; init; }
}

public sealed class EngineInfoDto
{
    public string Name { get; init; } = "";

    public string Version { get; init; } = "";

    public int Pid { get; init; }

    public bool Elevated { get; init; }

    public string Transport { get; init; } = "";
}

public sealed class ProtocolHelloResponseDto
{
    public string ProtocolVersion { get; init; } = "";

    public EngineInfoDto Engine { get; init; } = new();

    public IReadOnlyList<string> Capabilities { get; init; } = [];
}

public sealed class PingResponseDto
{
    public string Message { get; init; } = "";

    public string ProtocolVersion { get; init; } = "";

    public string Engine { get; init; } = "";

    public int Pid { get; init; }
}

public sealed class AcceptedResponseDto
{
    public bool Accepted { get; init; }
}

public sealed class VolumeListResponseDto
{
    public IReadOnlyList<VolumeSnapshot> Volumes { get; init; } = [];
}

public sealed class ScanStartResponseDto
{
    public string ScanId { get; init; } = "";

    public string RootPath { get; init; } = "";

    public ScanNodeDto RootNode { get; init; } = new();
}

public sealed class ScanCancelResponseDto
{
    public string ScanId { get; init; } = "";

    public bool Accepted { get; init; }
}

public sealed class ScanChildrenResponseDto
{
    public string ScanId { get; init; } = "";

    public string NodeId { get; init; } = "";

    public bool Complete { get; init; }

    public int Offset { get; init; }

    public int Limit { get; init; }

    public int TotalChildren { get; init; }

    public bool HasMore { get; init; }

    public IReadOnlyList<ScanNodeDto> Children { get; init; } = [];
}

public sealed class EngineReadyNotificationDto
{
    public string ProtocolVersion { get; init; } = "";

    public string Engine { get; init; } = "";

    public int Pid { get; init; }

    public string Transport { get; init; } = "";
}

public sealed class ScanCompletedNotificationDto
{
    public string ScanId { get; init; } = "";

    public string RootPath { get; init; } = "";

    public long TotalBytes { get; init; }

    public int FileCount { get; init; }

    public int DirectoryCount { get; init; }

    public long DurationMs { get; init; }
}

public sealed class ScanFailedNotificationDto
{
    public string ScanId { get; init; } = "";

    public string Message { get; init; } = "";

    public string Details { get; init; } = "";
}

public sealed class ScanNodeUpdatedNotificationDto
{
    public string ScanId { get; init; } = "";

    public ScanNodeDto Node { get; init; } = new();
}

public sealed class ScanProgressNotificationDto
{
    public string ScanId { get; init; } = "";

    public string RootPath { get; init; } = "";

    public int DirectoriesProcessed { get; init; }

    public int DirectoriesQueued { get; init; }

    public int FilesProcessed { get; init; }

    public long BytesScanned { get; init; }

    public double ApproximateProgress { get; init; }

    public string CurrentPath { get; init; } = "";

    public string Message { get; init; } = "";
}
