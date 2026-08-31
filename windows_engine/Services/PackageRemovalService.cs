using System.Security.Principal;
using System.Text.Json;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed class PackageRemovalService
{
    private static readonly HashSet<string> SupportedTargets = new(StringComparer.OrdinalIgnoreCase)
    {
        "Microsoft.MicrosoftSolitaireCollection",
        "Clipchamp.Clipchamp",
        "Microsoft.BingNews",
    };

    private static readonly TimeSpan StepTimeout = TimeSpan.FromMinutes(3);

    private const string RemoveExistingUsersScript = """
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        $WarningPreference = 'SilentlyContinue'
        $target = $env:WINDOWS_UTILITY_PACKAGE_TARGET
        $details = @()
        $errors = @()
        $removed = 0
        try {
          $packages = @(Get-AppxPackage -AllUsers -Name $target)
          $blocked = @($packages | Where-Object { $_.NonRemovable -eq $true })
          foreach ($package in $blocked) {
            $errors += "Windows marks $($package.PackageFullName) as non-removable."
          }
          $removable = @($packages | Where-Object { $_.NonRemovable -ne $true } | Sort-Object PackageFullName -Unique)
          foreach ($package in $removable) {
            try {
              Remove-AppxPackage -Package $package.PackageFullName -AllUsers -Confirm:$false -ErrorAction Stop
              $removed++
              $details += "Removed $($package.PackageFullName)"
            } catch {
              $errors += "Could not remove $($package.PackageFullName): $($_.Exception.Message)"
            }
          }
          $remaining = @(Get-AppxPackage -AllUsers -Name $target)
          foreach ($package in $remaining) {
            $errors += "Still registered: $($package.PackageFullName)"
          }
        } catch {
          $errors += $_.Exception.Message
        }
        $success = $errors.Count -eq 0
        $message = if ($success) {
          if ($removed -eq 0) { 'No existing user registrations remained.' }
          else { "Removed $removed package registration(s) across all existing users." }
        } else { 'One or more existing-user registrations could not be removed.' }
        [pscustomobject]@{
          success = $success
          affectedItems = $removed
          message = $message
          details = @($details + $errors)
        } | ConvertTo-Json -Compress -Depth 5
        """;

    private const string DeprovisionScript = """
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        $WarningPreference = 'SilentlyContinue'
        $target = $env:WINDOWS_UTILITY_PACKAGE_TARGET
        $details = @()
        $errors = @()
        $removed = 0
        try {
          $packages = @(Get-AppxProvisionedPackage -Online | Where-Object {
            $_.DisplayName -ieq $target -or $_.PackageName -like "$target`_*"
          })
          foreach ($package in $packages) {
            try {
              Remove-AppxProvisionedPackage -Online -AllUsers -PackageName $package.PackageName -ErrorAction Stop | Out-Null
              $removed++
              $details += "Deprovisioned $($package.PackageName)"
            } catch {
              $errors += "Could not deprovision $($package.PackageName): $($_.Exception.Message)"
            }
          }
          $remaining = @(Get-AppxProvisionedPackage -Online | Where-Object {
            $_.DisplayName -ieq $target -or $_.PackageName -like "$target`_*"
          })
          foreach ($package in $remaining) {
            $errors += "Still provisioned: $($package.PackageName)"
          }
        } catch {
          $errors += $_.Exception.Message
        }
        $success = $errors.Count -eq 0
        $message = if ($success) {
          if ($removed -eq 0) { 'The package was already absent from the system image.' }
          else { "Removed $removed provisioned package(s) from the system image." }
        } else { 'The package could not be fully removed from the system image.' }
        [pscustomobject]@{
          success = $success
          affectedItems = $removed
          message = $message
          details = @($details + $errors)
        } | ConvertTo-Json -Compress -Depth 5
        """;

    private const string DisableReinstallTriggersScript = """
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        $WarningPreference = 'SilentlyContinue'
        $target = $env:WINDOWS_UTILITY_PACKAGE_TARGET
        $needle = $target.ToLowerInvariant()
        $details = @()
        $errors = @()
        $affected = 0
        try {
          $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object {
            $actionText = @(($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments) $($_.WorkingDirectory)" })) -join ' '
            $haystack = "$($_.TaskPath)$($_.TaskName) $actionText".ToLowerInvariant()
            $haystack.Contains($needle)
          })
          foreach ($task in $tasks) {
            try {
              Disable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null
              $affected++
              $details += "Disabled scheduled task $($task.TaskPath)$($task.TaskName)"
            } catch {
              $errors += "Could not disable task $($task.TaskPath)$($task.TaskName): $($_.Exception.Message)"
            }
          }

          $services = @(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object {
            $haystack = "$($_.Name) $($_.DisplayName) $($_.PathName)".ToLowerInvariant()
            $haystack.Contains($needle)
          })
          foreach ($service in $services) {
            try {
              if ($service.State -eq 'Running') {
                Stop-Service -Name $service.Name -Force -ErrorAction Stop
              }
              Set-Service -Name $service.Name -StartupType Disabled -ErrorAction Stop
              $affected++
              $details += "Disabled service $($service.Name)"
            } catch {
              $errors += "Could not disable service $($service.Name): $($_.Exception.Message)"
            }
          }

          $taskFailures = @(Get-ScheduledTask -ErrorAction Stop | Where-Object {
            $actionText = @(($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments) $($_.WorkingDirectory)" })) -join ' '
            $haystack = "$($_.TaskPath)$($_.TaskName) $actionText".ToLowerInvariant()
            $haystack.Contains($needle) -and $_.State -ne 'Disabled'
          })
          foreach ($task in $taskFailures) {
            $errors += "Reinstall task is still enabled: $($task.TaskPath)$($task.TaskName)"
          }

          $serviceFailures = @(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object {
            $haystack = "$($_.Name) $($_.DisplayName) $($_.PathName)".ToLowerInvariant()
            $haystack.Contains($needle) -and $_.StartMode -ne 'Disabled'
          })
          foreach ($service in $serviceFailures) {
            $errors += "Reinstall service is still enabled: $($service.Name)"
          }
        } catch {
          $errors += $_.Exception.Message
        }
        $success = $errors.Count -eq 0
        $message = if ($success) {
          if ($affected -eq 0) { 'No package-specific reinstall tasks or services were registered.' }
          else { "Disabled and verified $affected reinstall trigger(s)." }
        } else { 'One or more package-specific reinstall triggers remain enabled.' }
        [pscustomobject]@{
          success = $success
          affectedItems = $affected
          message = $message
          details = @($details + $errors)
        } | ConvertTo-Json -Compress -Depth 5
        """;

    public static bool IsSupportedTarget(string packageKey)
    {
        return SupportedTargets.Contains(packageKey);
    }

    public PackageRemovalResponseDto Execute(
        string packageKey,
        Action<PackageRemovalProgressDto> reportProgress)
    {
        DateTimeOffset startedAt = DateTimeOffset.UtcNow;

        if (!IsSupportedTarget(packageKey))
        {
            return Failure(
                packageKey,
                "TARGET_NOT_ALLOWED",
                "Complete removal is limited to the approved non-essential package targets.",
                startedAt,
                elevated: IsElevated());
        }

        bool elevated = IsElevated();
        if (!elevated)
        {
            return Failure(
                packageKey,
                "ELEVATION_REQUIRED",
                "The removal helper did not receive administrator privileges.",
                startedAt,
                elevated: false);
        }

        var steps = new List<PackageRemovalStepDto>();
        RestorePointAttempt restorePoint = new RestorePointService().Create(
            packageKey,
            reportProgress);
        steps.Add(restorePoint.Step);

        if (!restorePoint.Succeeded)
        {
            string guidance = restorePoint.Guidance ??
                "Open System Protection, enable it for the Windows drive, and retry.";
            return new PackageRemovalResponseDto
            {
                PackageKey = packageKey,
                Succeeded = false,
                PartialFailure = false,
                Elevated = true,
                RemovalStarted = false,
                Outcome = "blocked",
                Message = $"Removal was blocked because a verified System Restore Point could not be created. {guidance}",
                FailureCode = restorePoint.FailureCode ?? "RESTORE_POINT_FAILED",
                RecoveryGuidance = guidance,
                StartedAtUtc = startedAt,
                CompletedAtUtc = DateTimeOffset.UtcNow,
                Steps = steps,
            };
        }

        steps.Add(RunStep(
            packageKey,
            2,
            "existingUsers",
            "Remove for every existing user",
            "Removing package registrations from existing user profiles…",
            RemoveExistingUsersScript,
            reportProgress));
        steps.Add(RunStep(
            packageKey,
            3,
            "systemImage",
            "Deprovision from the system image",
            "Removing future-user provisioning from the Windows image…",
            DeprovisionScript,
            reportProgress));
        steps.Add(RunStep(
            packageKey,
            4,
            "reinstallTriggers",
            "Disable reinstall triggers",
            "Finding and disabling package-specific scheduled tasks and services…",
            DisableReinstallTriggersScript,
            reportProgress));

        bool succeeded = steps.All(step => step.State == "succeeded");
        bool anySucceeded = steps.Any(step => step.State == "succeeded");
        bool partialFailure = !succeeded && anySucceeded;

        return new PackageRemovalResponseDto
        {
            PackageKey = packageKey,
            Succeeded = succeeded,
            PartialFailure = partialFailure,
            Elevated = true,
            RemovalStarted = true,
            Outcome = succeeded ? "succeeded" : partialFailure ? "partialFailure" : "failed",
            Message = succeeded
                ? "A restore point was created first. The package was then removed for existing and future users, and reinstall triggers were verified."
                : "Removal did not complete cleanly. Review each step before retrying.",
            FailureCode = succeeded ? null : "REMOVAL_INCOMPLETE",
            StartedAtUtc = startedAt,
            CompletedAtUtc = DateTimeOffset.UtcNow,
            Steps = steps,
        };
    }

    private static PackageRemovalStepDto RunStep(
        string packageKey,
        int stepIndex,
        string key,
        string title,
        string runningMessage,
        string script,
        Action<PackageRemovalProgressDto> reportProgress)
    {
        reportProgress(new PackageRemovalProgressDto
        {
            PackageKey = packageKey,
            Phase = "running",
            StepIndex = stepIndex,
            TotalSteps = 4,
            Message = runningMessage,
        });

        PackageRemovalStepDto result;
        try
        {
            string json = PowerShellRunner.Run(
                script,
                new Dictionary<string, string>
                {
                    ["WINDOWS_UTILITY_PACKAGE_TARGET"] = packageKey,
                },
                StepTimeout);
            result = ReadStepResult(json, key, title);
        }
        catch (Exception ex)
        {
            result = new PackageRemovalStepDto
            {
                Key = key,
                Title = title,
                State = "failed",
                Message = "Windows could not complete this step.",
                Details = [Limit(ex.Message, 2000)],
            };
        }

        reportProgress(new PackageRemovalProgressDto
        {
            PackageKey = packageKey,
            Phase = result.State,
            StepIndex = stepIndex,
            TotalSteps = 4,
            Message = result.Message,
            Step = result,
        });
        return result;
    }

    private static PackageRemovalStepDto ReadStepResult(string json, string key, string title)
    {
        using JsonDocument document = JsonDocument.Parse(json);
        JsonElement root = document.RootElement;
        bool success = root.TryGetProperty("success", out JsonElement successElement) &&
                       successElement.ValueKind == JsonValueKind.True;
        int affectedItems = root.TryGetProperty("affectedItems", out JsonElement affectedElement) &&
                            affectedElement.TryGetInt32(out int count)
            ? count
            : 0;
        string message = root.TryGetProperty("message", out JsonElement messageElement)
            ? messageElement.GetString() ?? ""
            : "";
        var details = new List<string>();
        if (root.TryGetProperty("details", out JsonElement detailsElement) &&
            detailsElement.ValueKind == JsonValueKind.Array)
        {
            foreach (JsonElement detail in detailsElement.EnumerateArray())
            {
                string? value = detail.GetString();
                if (!string.IsNullOrWhiteSpace(value))
                {
                    details.Add(Limit(value, 2000));
                }
            }
        }

        return new PackageRemovalStepDto
        {
            Key = key,
            Title = title,
            State = success ? "succeeded" : "failed",
            Message = string.IsNullOrWhiteSpace(message)
                ? success ? "Step completed and was verified." : "Step failed verification."
                : message,
            AffectedItems = affectedItems,
            Details = details,
        };
    }

    private static PackageRemovalResponseDto Failure(
        string packageKey,
        string code,
        string message,
        DateTimeOffset startedAt,
        bool elevated)
    {
        return new PackageRemovalResponseDto
        {
            PackageKey = packageKey,
            Succeeded = false,
            Elevated = elevated,
            Outcome = "failed",
            Message = message,
            FailureCode = code,
            StartedAtUtc = startedAt,
            CompletedAtUtc = DateTimeOffset.UtcNow,
        };
    }

    private static bool IsElevated()
    {
        if (!OperatingSystem.IsWindows())
        {
            return false;
        }

        using WindowsIdentity identity = WindowsIdentity.GetCurrent();
        var principal = new WindowsPrincipal(identity);
        return principal.IsInRole(WindowsBuiltInRole.Administrator);
    }

    private static string Limit(string value, int maxLength)
    {
        return value.Length <= maxLength ? value : value[..maxLength];
    }
}
