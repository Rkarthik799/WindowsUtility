namespace WindowsEngine.Models;

public sealed class LockingProcessDto
{
    public int Pid { get; init; }

    public string Name { get; init; } = "";

    public string DisplayName { get; init; } = "";

    public string ServiceName { get; init; } = "";
}

public sealed class SecureDeleteFileDto
{
    public string Path { get; init; } = "";

    public string Name { get; init; } = "";

    public long SizeBytes { get; init; }

    public DateTimeOffset LastWriteTimeUtc { get; init; }

    public string State { get; init; } = "unavailable";

    public string Message { get; init; } = "";

    public List<LockingProcessDto> LockingProcesses { get; init; } = [];
}

public sealed class SecureDeleteInspectResponseDto
{
    public string SelectionId { get; init; } = "";

    public DateTimeOffset ExpiresAtUtc { get; init; }

    public int Passes { get; init; } = 3;

    public long TotalBytes { get; init; }

    public bool CanDelete { get; init; }

    public List<SecureDeleteFileDto> Files { get; init; } = [];
}

public sealed class SecureDeleteProgressDto
{
    public string OperationId { get; init; } = "";

    public string Path { get; init; } = "";

    public string FileName { get; init; } = "";

    public int FileIndex { get; init; }

    public int FileCount { get; init; }

    public int PassIndex { get; init; }

    public int PassCount { get; init; } = 3;

    public long BytesProcessed { get; init; }

    public long TotalBytesToProcess { get; init; }

    public double Progress { get; init; }

    public string Phase { get; init; } = "";

    public string Message { get; init; } = "";
}

public sealed class SecureDeleteFileResultDto
{
    public string Path { get; init; } = "";

    public string Name { get; init; } = "";

    public string State { get; init; } = "failed";

    public string Message { get; init; } = "";

    public long SizeBytes { get; init; }

    public int PassesCompleted { get; init; }

    public List<LockingProcessDto> LockingProcesses { get; init; } = [];
}

public sealed class SecureDeleteResponseDto
{
    public string OperationId { get; init; } = "";

    public bool Succeeded { get; init; }

    public bool Started { get; init; }

    public string Outcome { get; init; } = "failed";

    public string Message { get; init; } = "";

    public string? FailureCode { get; init; }

    public int Passes { get; init; } = 3;

    public long BytesOverwritten { get; init; }

    public DateTimeOffset StartedAtUtc { get; init; }

    public DateTimeOffset CompletedAtUtc { get; init; }

    public List<SecureDeleteFileResultDto> Files { get; init; } = [];
}

public sealed class DropTargetResponseDto
{
    public bool Enabled { get; init; }

    public string Message { get; init; } = "";

    public string? FailureCode { get; init; }
}

public sealed class FilesDroppedNotificationDto
{
    public List<string> Paths { get; init; } = [];
}
