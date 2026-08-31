using System.Text.Json;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed class RestorePointService
{
    private static readonly TimeSpan CreationTimeout = TimeSpan.FromMinutes(8);

    private const string CreateRestorePointScript = """
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        $WarningPreference = 'SilentlyContinue'
        $InformationPreference = 'SilentlyContinue'

        $description = $env:WINDOWS_UTILITY_RESTORE_DESCRIPTION
        $restoreKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        $frequencyName = 'SystemRestorePointCreationFrequency'
        $hadFrequency = $false
        $previousFrequency = $null

        try {
          $existing = Get-ItemProperty -LiteralPath $restoreKey -Name $frequencyName -ErrorAction SilentlyContinue
          if ($null -ne $existing) {
            $hadFrequency = $true
            $previousFrequency = $existing.$frequencyName
          }

          New-Item -Path $restoreKey -Force -ErrorAction Stop | Out-Null
          Set-ItemProperty -LiteralPath $restoreKey -Name $frequencyName -Value 0 -ErrorAction Stop

          $before = @(Get-CimInstance -Namespace 'root/default' -ClassName SystemRestore -ErrorAction Stop)
          $beforeSequences = @($before | ForEach-Object { [uint32]$_.SequenceNumber })

          Checkpoint-Computer -Description $description -RestorePointType MODIFY_SETTINGS -ErrorAction Stop

          $after = @(Get-CimInstance -Namespace 'root/default' -ClassName SystemRestore -ErrorAction Stop)
          $created = @($after | Where-Object {
            $_.Description -eq $description -and
            $beforeSequences -notcontains [uint32]$_.SequenceNumber
          } | Sort-Object SequenceNumber -Descending | Select-Object -First 1)

          if ($created.Count -ne 1) {
            [pscustomobject]@{
              success = $false
              failureCode = 'RESTORE_POINT_NOT_VERIFIED'
              message = 'Windows did not expose a newly created restore point for verification.'
              guidance = 'Check available disk space and the Volume Shadow Copy service, then retry.'
              description = $description
              sequenceNumber = $null
              creationTime = $null
              details = @('Removal was not started because a fresh restore point could not be verified.')
            } | ConvertTo-Json -Compress -Depth 5
          } else {
            $point = $created[0]
            [pscustomobject]@{
              success = $true
              failureCode = $null
              message = 'A fresh System Restore Point was created and verified.'
              guidance = $null
              description = $point.Description
              sequenceNumber = [uint32]$point.SequenceNumber
              creationTime = [string]$point.CreationTime
              details = @("Restore point #$($point.SequenceNumber): $($point.Description)")
            } | ConvertTo-Json -Compress -Depth 5
          }
        } catch {
          $errorMessage = $_.Exception.Message
          $failureCode = 'RESTORE_POINT_FAILED'
          $guidance = 'Open System Protection, confirm protection is enabled for the Windows drive, and retry.'

          if ($errorMessage -match '(?i)disabled|not enabled|no enabled devices|system protection') {
            $failureCode = 'SYSTEM_PROTECTION_DISABLED'
            $guidance = 'Turn on System Protection for the Windows drive in System Properties, allocate restore-point disk space, and retry.'
          } elseif ($errorMessage -match '(?i)shadow copy|volume shadow|\bVSS\b') {
            $failureCode = 'VSS_UNAVAILABLE'
            $guidance = 'Confirm the Volume Shadow Copy service can run and that the Windows drive has enough free space, then retry.'
          } elseif ($errorMessage -match '(?i)access.*denied|administrator') {
            $failureCode = 'RESTORE_POINT_ACCESS_DENIED'
            $guidance = 'Approve the administrator prompt and verify that local policy allows System Restore, then retry.'
          }

          [pscustomobject]@{
            success = $false
            failureCode = $failureCode
            message = $errorMessage
            guidance = $guidance
            description = $description
            sequenceNumber = $null
            creationTime = $null
            details = @('Removal was blocked before any package changes were made.')
          } | ConvertTo-Json -Compress -Depth 5
        } finally {
          if ($hadFrequency) {
            Set-ItemProperty -LiteralPath $restoreKey -Name $frequencyName -Value $previousFrequency -ErrorAction SilentlyContinue
          } else {
            Remove-ItemProperty -LiteralPath $restoreKey -Name $frequencyName -ErrorAction SilentlyContinue
          }
        }
        """;

    public RestorePointAttempt Create(
        string packageKey,
        Action<PackageRemovalProgressDto> reportProgress)
    {
        const int stepIndex = 1;
        string description = $"Windows Utility - before removing {packageKey}";

        reportProgress(new PackageRemovalProgressDto
        {
            PackageKey = packageKey,
            Phase = "restorePointChecking",
            StepIndex = stepIndex,
            TotalSteps = 4,
            Message = "Checking System Protection and preparing a fresh restore point. Removal has not started.",
        });

        try
        {
            string json = PowerShellRunner.Run(
                CreateRestorePointScript,
                new Dictionary<string, string>
                {
                    ["WINDOWS_UTILITY_RESTORE_DESCRIPTION"] = description,
                },
                CreationTimeout,
                elapsed => reportProgress(new PackageRemovalProgressDto
                {
                    PackageKey = packageKey,
                    Phase = "restorePointCreating",
                    StepIndex = stepIndex,
                    TotalSteps = 4,
                    ElapsedSeconds = (int)elapsed.TotalSeconds,
                    Message = $"Windows is creating and verifying the restore point ({(int)elapsed.TotalSeconds}s elapsed). Removal has not started.",
                }));

            return ReadResult(json, packageKey, reportProgress);
        }
        catch (TimeoutException ex)
        {
            return CompleteFailure(
                packageKey,
                "RESTORE_POINT_TIMEOUT",
                "Windows did not finish creating the restore point within eight minutes.",
                "Check System Protection, free disk space, and the Volume Shadow Copy service, then retry.",
                ex.Message,
                reportProgress);
        }
        catch (Exception ex)
        {
            return CompleteFailure(
                packageKey,
                "RESTORE_POINT_FAILED",
                "Windows could not create and verify a System Restore Point.",
                "Open System Protection, confirm protection is enabled for the Windows drive, and retry.",
                ex.Message,
                reportProgress);
        }
    }

    private static RestorePointAttempt ReadResult(
        string json,
        string packageKey,
        Action<PackageRemovalProgressDto> reportProgress)
    {
        using JsonDocument document = JsonDocument.Parse(json);
        JsonElement root = document.RootElement;
        bool success = root.TryGetProperty("success", out JsonElement successElement) &&
                       successElement.ValueKind == JsonValueKind.True;
        string failureCode = ReadString(root, "failureCode");
        string message = ReadString(root, "message");
        string guidance = ReadString(root, "guidance");
        string description = ReadString(root, "description");
        int sequenceNumber = root.TryGetProperty("sequenceNumber", out JsonElement sequenceElement) &&
                             sequenceElement.TryGetInt32(out int sequence)
            ? sequence
            : 0;
        List<string> details = ReadDetails(root);
        if (success && sequenceNumber > 0)
        {
            details.Add($"Verified sequence number: {sequenceNumber}");
        }

        var step = new PackageRemovalStepDto
        {
            Key = "restorePoint",
            Title = "Create System Restore Point",
            State = success ? "succeeded" : "failed",
            Message = string.IsNullOrWhiteSpace(message)
                ? success
                    ? "A fresh restore point was created and verified."
                    : "The required restore point could not be created."
                : message,
            AffectedItems = success ? 1 : 0,
            Details = details,
        };

        reportProgress(new PackageRemovalProgressDto
        {
            PackageKey = packageKey,
            Phase = success ? "restorePointSucceeded" : "restorePointFailed",
            StepIndex = 1,
            TotalSteps = 4,
            Message = step.Message,
            Step = step,
        });

        return new RestorePointAttempt(
            step,
            success ? null : string.IsNullOrWhiteSpace(failureCode) ? "RESTORE_POINT_FAILED" : failureCode,
            success ? null : string.IsNullOrWhiteSpace(guidance)
                ? "Open System Protection, enable it for the Windows drive, and retry."
                : guidance,
            description,
            sequenceNumber);
    }

    private static RestorePointAttempt CompleteFailure(
        string packageKey,
        string failureCode,
        string message,
        string guidance,
        string detail,
        Action<PackageRemovalProgressDto> reportProgress)
    {
        var step = new PackageRemovalStepDto
        {
            Key = "restorePoint",
            Title = "Create System Restore Point",
            State = "failed",
            Message = message,
            Details = [detail],
        };
        reportProgress(new PackageRemovalProgressDto
        {
            PackageKey = packageKey,
            Phase = "restorePointFailed",
            StepIndex = 1,
            TotalSteps = 4,
            Message = message,
            Step = step,
        });
        return new RestorePointAttempt(step, failureCode, guidance, "", 0);
    }

    private static string ReadString(JsonElement root, string propertyName)
    {
        return root.TryGetProperty(propertyName, out JsonElement element) &&
               element.ValueKind == JsonValueKind.String
            ? element.GetString() ?? ""
            : "";
    }

    private static List<string> ReadDetails(JsonElement root)
    {
        var details = new List<string>();
        if (!root.TryGetProperty("details", out JsonElement element) ||
            element.ValueKind != JsonValueKind.Array)
        {
            return details;
        }

        foreach (JsonElement item in element.EnumerateArray())
        {
            string? value = item.GetString();
            if (!string.IsNullOrWhiteSpace(value))
            {
                details.Add(value.Length <= 2000 ? value : value[..2000]);
            }
        }

        return details;
    }
}

public sealed record RestorePointAttempt(
    PackageRemovalStepDto Step,
    string? FailureCode,
    string? Guidance,
    string Description,
    int SequenceNumber)
{
    public bool Succeeded => Step.State == "succeeded";
}
