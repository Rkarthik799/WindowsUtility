namespace WindowsEngine.Models;

public sealed class AppPackageDto
{
    public string PackageKey { get; init; } = "";

    public string Name { get; init; } = "";

    public string PackageFullName { get; init; } = "";

    public string PackageFamilyName { get; init; } = "";

    public string Publisher { get; init; } = "";

    public string Version { get; init; } = "";

    public string InstallLocation { get; init; } = "";

    public bool InstalledForCurrentUser { get; init; }

    public bool Provisioned { get; init; }

    public string Scope { get; init; } = "";
}

public sealed class PackageInventoryResponseDto
{
    public IReadOnlyList<AppPackageDto> Packages { get; init; } = [];

    public int CurrentUserPackageCount { get; init; }

    public int ProvisionedPackageCount { get; init; }

    public bool ProvisionedAvailable { get; init; }

    public string ProvisionedSource { get; init; } = "unavailable";

    public string? ProvisionedError { get; init; }
}
