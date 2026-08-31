using System.Diagnostics;
using System.Runtime.Versioning;
using System.Text;
using System.Text.Json;
using Microsoft.Win32;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed class PackageInventoryService
{
    private static readonly TimeSpan CurrentUserTimeout = TimeSpan.FromSeconds(60);
    private static readonly TimeSpan ProvisionedTimeout = TimeSpan.FromSeconds(60);
    private const string ProvisionedRegistryPath =
        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Applications";
    private const string DeprovisionedRegistryPath =
        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned";

    private const string CurrentUserQuery = """
        $packages = @(Get-AppxPackage | Select-Object `
          @{Name='name';Expression={$_.Name}}, `
          @{Name='packageFullName';Expression={$_.PackageFullName}}, `
          @{Name='packageFamilyName';Expression={$_.PackageFamilyName}}, `
          @{Name='publisher';Expression={$_.Publisher}}, `
          @{Name='version';Expression={$_.Version.ToString()}}, `
          @{Name='installLocation';Expression={$_.InstallLocation}})
        $packages | ConvertTo-Json -Depth 4
        """;

    private const string ProvisionedQuery = """
        $packages = @(Get-AppxProvisionedPackage -Online | Select-Object `
          @{Name='name';Expression={ if ($_.DisplayName) { $_.DisplayName } else { ($_.PackageName -split '_')[0] } }}, `
          @{Name='packageFullName';Expression={$_.PackageName}}, `
          @{Name='packageFamilyName';Expression={
            if ($_.PackageName) {
              $parts = @($_.PackageName -split '_')
              $identityName = if ($_.DisplayName) { $_.DisplayName } else { $parts[0] }
              $publisherId = if ($parts.Count -gt 1) { $parts[$parts.Count - 1] } else { '' }
              if ($publisherId) { "${identityName}_${publisherId}" } else { $identityName }
            } else { '' }
          }}, `
          @{Name='publisher';Expression={ '' }}, `
          @{Name='version';Expression={ if ($_.Version) { $_.Version.ToString() } else { '' } }}, `
          @{Name='installLocation';Expression={$_.InstallLocation}})
        $packages | ConvertTo-Json -Depth 4
        """;

    public PackageInventoryResponseDto ListPackages()
    {
        Task<List<PackageRecord>> currentUserTask = Task.Run(ReadCurrentUserPackages);
        Task<ProvisionedInventoryResult> provisionedTask = Task.Run(ReadProvisionedPackagesSafe);

        Task.WaitAll(currentUserTask, provisionedTask);
        List<PackageRecord> currentUserPackages = currentUserTask.Result;
        ProvisionedInventoryResult provisionedResult = provisionedTask.Result;
        List<PackageRecord> provisionedPackages = provisionedResult.Packages;

        Dictionary<string, PackageRecord> merged = new(StringComparer.OrdinalIgnoreCase);
        foreach (PackageRecord record in currentUserPackages)
        {
            merged[record.PackageKey] = record with { InstalledForCurrentUser = true };
        }

        foreach (PackageRecord record in provisionedPackages)
        {
            if (merged.TryGetValue(record.PackageKey, out PackageRecord? existing))
            {
                merged[record.PackageKey] = existing with
                {
                    Provisioned = true,
                    Scope = "both",
                    Name = string.IsNullOrWhiteSpace(existing.Name) ? record.Name : existing.Name,
                    PackageFullName = string.IsNullOrWhiteSpace(existing.PackageFullName)
                        ? record.PackageFullName
                        : existing.PackageFullName,
                    PackageFamilyName = string.IsNullOrWhiteSpace(existing.PackageFamilyName)
                        ? record.PackageFamilyName
                        : existing.PackageFamilyName,
                };
            }
            else
            {
                merged[record.PackageKey] = record with { Provisioned = true };
            }
        }

        List<AppPackageDto> packages = merged.Values
            .Select(package => package.ToDto())
            .OrderBy(package => package.Name, StringComparer.OrdinalIgnoreCase)
            .ToList();

        return new PackageInventoryResponseDto
        {
            Packages = packages,
            CurrentUserPackageCount = currentUserPackages.Count,
            ProvisionedPackageCount = provisionedPackages.Count,
            ProvisionedAvailable = provisionedResult.Available,
            ProvisionedSource = provisionedResult.Source,
            ProvisionedError = provisionedResult.Error,
        };
    }

    private List<PackageRecord> ReadCurrentUserPackages()
    {
        return ReadPackages(CurrentUserQuery, provisioned: false, timeout: CurrentUserTimeout);
    }

    private List<PackageRecord> ReadProvisionedPackages()
    {
        return ReadPackages(ProvisionedQuery, provisioned: true, timeout: ProvisionedTimeout);
    }

    private ProvisionedInventoryResult ReadProvisionedPackagesSafe()
    {
        if (!OperatingSystem.IsWindows())
        {
            return new ProvisionedInventoryResult(
                [],
                false,
                "unavailable",
                "Provisioned package inventory is only available on Windows.");
        }

        string? commandError = null;
        try
        {
            List<PackageRecord> packages = ReadProvisionedPackages();
            if (packages.Count > 0)
            {
                return new ProvisionedInventoryResult(
                    packages,
                    true,
                    "onlineImage",
                    null);
            }
        }
        catch (Exception ex)
        {
            commandError = ex.Message;
        }

        try
        {
            List<PackageRecord> packages = ReadProvisionedPackagesFromRegistry();
            return new ProvisionedInventoryResult(packages, true, "registry", null);
        }
        catch (Exception registryError)
        {
            string message = commandError is null
                ? registryError.Message
                : $"Online-image query failed: {commandError} Registry fallback failed: {registryError.Message}";
            return new ProvisionedInventoryResult(
                [],
                false,
                "unavailable",
                message);
        }
    }

    [SupportedOSPlatform("windows")]
    private static List<PackageRecord> ReadProvisionedPackagesFromRegistry()
    {
        using RegistryKey applications = Registry.LocalMachine.OpenSubKey(
            ProvisionedRegistryPath,
            writable: false) ?? throw new InvalidOperationException(
            "The AppX provisioned-package registry store is unavailable.");
        using RegistryKey? deprovisioned = Registry.LocalMachine.OpenSubKey(
            DeprovisionedRegistryPath,
            writable: false);

        HashSet<string> excludedFamilies = deprovisioned is null
            ? new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            : new HashSet<string>(
                deprovisioned.GetSubKeyNames(),
                StringComparer.OrdinalIgnoreCase);
        Dictionary<string, PackageRecord> records = new(StringComparer.OrdinalIgnoreCase);

        foreach (string packageFullName in applications.GetSubKeyNames())
        {
            string packageKey = GetPackageKey(packageFullName);
            string packageFamilyName = GetPackageFamilyName(packageFullName);
            if (string.IsNullOrWhiteSpace(packageKey) ||
                excludedFamilies.Contains(packageFamilyName))
            {
                continue;
            }

            using RegistryKey? packageKeyHandle = applications.OpenSubKey(
                packageFullName,
                writable: false);
            string manifestPath = packageKeyHandle?.GetValue("Path") as string ?? "";
            var candidate = new PackageRecord
            {
                PackageKey = packageKey,
                Name = packageKey,
                PackageFullName = packageFullName,
                PackageFamilyName = packageFamilyName,
                Version = GetPackageVersion(packageFullName),
                InstallLocation = GetInstallLocation(manifestPath),
                InstalledForCurrentUser = false,
                Provisioned = true,
                Scope = "provisioned",
            };

            if (!records.TryGetValue(packageKey, out PackageRecord? existing) ||
                CompareVersions(candidate.Version, existing.Version) > 0)
            {
                records[packageKey] = candidate;
            }
        }

        return records.Values.ToList();
    }

    private static string GetPackageFamilyName(string packageFullName)
    {
        string[] parts = packageFullName.Split('_');
        return parts.Length > 1 ? $"{parts[0]}_{parts[^1]}" : parts[0];
    }

    private static string GetPackageVersion(string packageFullName)
    {
        string[] parts = packageFullName.Split('_');
        return parts.Length > 1 ? parts[1] : "";
    }

    private static string GetInstallLocation(string manifestPath)
    {
        if (string.IsNullOrWhiteSpace(manifestPath))
        {
            return "";
        }

        string? directory = Path.GetDirectoryName(manifestPath);
        if (directory is not null &&
            Path.GetFileName(directory).Equals(
                "AppxMetadata",
                StringComparison.OrdinalIgnoreCase))
        {
            directory = Path.GetDirectoryName(directory);
        }

        return directory ?? "";
    }

    private static int CompareVersions(string left, string right)
    {
        bool leftParsed = Version.TryParse(left, out Version? leftVersion);
        bool rightParsed = Version.TryParse(right, out Version? rightVersion);
        if (leftParsed && rightParsed)
        {
            return leftVersion!.CompareTo(rightVersion);
        }

        return string.Compare(left, right, StringComparison.OrdinalIgnoreCase);
    }

    private static List<PackageRecord> ReadPackages(string script, bool provisioned, TimeSpan? timeout = null)
    {
        string json = RunPowerShell(script, timeout);
        return ParsePackagesJson(json, provisioned);
    }

    private static string RunPowerShell(string script, TimeSpan? timeout = null)
    {
        using var process = new Process
        {
            StartInfo = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
            },
        };

        process.StartInfo.ArgumentList.Add("-NoProfile");
        process.StartInfo.ArgumentList.Add("-ExecutionPolicy");
        process.StartInfo.ArgumentList.Add("Bypass");
        process.StartInfo.ArgumentList.Add("-Command");
        process.StartInfo.ArgumentList.Add(script);

        process.Start();
        Task<string> stdoutTask = process.StandardOutput.ReadToEndAsync();
        Task<string> stderrTask = process.StandardError.ReadToEndAsync();

        if (timeout is not null)
        {
            if (!process.WaitForExit((int)timeout.Value.TotalMilliseconds))
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                throw new TimeoutException(
                    $"PowerShell did not complete within {timeout.Value.TotalSeconds:0.#} seconds.");
            }
        }
        else
        {
            process.WaitForExit();
        }

        Task.WaitAll(stdoutTask, stderrTask);
        string stdout = stdoutTask.Result;
        string stderr = stderrTask.Result;

        if (process.ExitCode != 0)
        {
            string message = string.IsNullOrWhiteSpace(stderr) ? stdout.Trim() : stderr.Trim();
            throw new InvalidOperationException(
                string.IsNullOrWhiteSpace(message)
                    ? $"PowerShell exited with code {process.ExitCode}."
                    : message);
        }

        return stdout.Trim();
    }

    private static List<PackageRecord> ParsePackagesJson(string json, bool provisioned)
    {
        if (string.IsNullOrWhiteSpace(json))
        {
            return [];
        }

        using JsonDocument document = JsonDocument.Parse(json);
        List<PackageRecord> packages = [];

        if (document.RootElement.ValueKind == JsonValueKind.Array)
        {
            foreach (JsonElement element in document.RootElement.EnumerateArray())
            {
                PackageRecord? record = ReadPackageRecord(element, provisioned);
                if (record is not null)
                {
                    packages.Add(record);
                }
            }
        }
        else if (document.RootElement.ValueKind == JsonValueKind.Object)
        {
            PackageRecord? record = ReadPackageRecord(document.RootElement, provisioned);
            if (record is not null)
            {
                packages.Add(record);
            }
        }

        return packages;
    }

    private static PackageRecord? ReadPackageRecord(JsonElement element, bool provisioned)
    {
        string packageKey = provisioned
            ? ReadString(element, "name")
            : ReadString(element, "name");

        if (string.IsNullOrWhiteSpace(packageKey))
        {
            string? packageFullName = ReadString(element, "packageFullName");
            packageKey = GetPackageKey(packageFullName);
        }

        if (string.IsNullOrWhiteSpace(packageKey))
        {
            return null;
        }

        string packageFullNameValue = ReadString(element, "packageFullName");
        string packageFamilyNameValue = ReadString(element, "packageFamilyName");
        string nameValue = ReadString(element, "name");

        return new PackageRecord
        {
            PackageKey = packageKey,
            Name = string.IsNullOrWhiteSpace(nameValue) ? packageKey : nameValue,
            PackageFullName = string.IsNullOrWhiteSpace(packageFullNameValue)
                ? packageKey
                : packageFullNameValue,
            PackageFamilyName = string.IsNullOrWhiteSpace(packageFamilyNameValue)
                ? packageKey
                : packageFamilyNameValue,
            Publisher = ReadString(element, "publisher"),
            Version = ReadString(element, "version"),
            InstallLocation = ReadString(element, "installLocation"),
            InstalledForCurrentUser = !provisioned,
            Provisioned = provisioned,
            Scope = provisioned ? "provisioned" : "perUser",
        };
    }

    private static string GetPackageKey(string? packageFullName)
    {
        if (string.IsNullOrWhiteSpace(packageFullName))
        {
            return "";
        }

        int separatorIndex = packageFullName.IndexOf('_');
        return separatorIndex > 0 ? packageFullName[..separatorIndex] : packageFullName;
    }

    private static string ReadString(JsonElement element, string propertyName)
    {
        return element.ValueKind == JsonValueKind.Object &&
               element.TryGetProperty(propertyName, out JsonElement value) &&
               value.ValueKind is JsonValueKind.String or JsonValueKind.Number
            ? value.ToString() ?? ""
            : "";
    }

    private sealed record PackageRecord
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

        public PackageRecord WithScope(string scope)
        {
            return this with { Scope = scope };
        }

        public AppPackageDto ToDto()
        {
            return new AppPackageDto
            {
                PackageKey = PackageKey,
                Name = Name,
                PackageFullName = PackageFullName,
                PackageFamilyName = PackageFamilyName,
                Publisher = Publisher,
                Version = Version,
                InstallLocation = InstallLocation,
                InstalledForCurrentUser = InstalledForCurrentUser,
                Provisioned = Provisioned,
                Scope = Scope,
            };
        }
    }

    private sealed record ProvisionedInventoryResult(
        List<PackageRecord> Packages,
        bool Available,
        string Source,
        string? Error);
}
