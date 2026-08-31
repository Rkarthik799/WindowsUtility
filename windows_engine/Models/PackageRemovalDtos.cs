namespace WindowsEngine.Models;

public sealed class PackageRemovalStepDto
{
    public string Key { get; init; } = "";

    public string Title { get; init; } = "";

    public string State { get; init; } = "pending";

    public string Message { get; init; } = "";

    public int AffectedItems { get; init; }

    public List<string> Details { get; init; } = [];
}

public sealed class PackageRemovalProgressDto
{
    public string PackageKey { get; init; } = "";

    public string Phase { get; init; } = "";

    public int StepIndex { get; init; }

    public int TotalSteps { get; init; } = 4;

    public int ElapsedSeconds { get; init; }

    public string Message { get; init; } = "";

    public PackageRemovalStepDto? Step { get; init; }
}

public sealed class PackageRemovalResponseDto
{
    public string PackageKey { get; init; } = "";

    public bool Succeeded { get; init; }

    public bool Cancelled { get; init; }

    public bool PartialFailure { get; init; }

    public bool Elevated { get; init; }

    public bool RemovalStarted { get; init; }

    public string Outcome { get; init; } = "failed";

    public string Message { get; init; } = "";

    public string? FailureCode { get; init; }

    public string? RecoveryGuidance { get; init; }

    public DateTimeOffset StartedAtUtc { get; init; }

    public DateTimeOffset CompletedAtUtc { get; init; }

    public List<PackageRemovalStepDto> Steps { get; init; } = [];
}

public sealed class ElevatedPipeMessageDto
{
    public string Kind { get; init; } = "";

    public PackageRemovalProgressDto? Progress { get; init; }

    public PackageRemovalResponseDto? Result { get; init; }
}
