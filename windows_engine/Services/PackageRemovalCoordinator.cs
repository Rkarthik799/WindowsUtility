using System.ComponentModel;
using System.Diagnostics;
using System.IO.Pipes;
using System.Text.Json;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed class PackageRemovalCoordinator
{
    private const int ErrorCancelled = 1223;
    private readonly Action<string, object?> _writeNotification;

    public PackageRemovalCoordinator(Action<string, object?> writeNotification)
    {
        _writeNotification = writeNotification;
    }

    public PackageRemovalResponseDto Remove(string packageKey)
    {
        DateTimeOffset startedAt = DateTimeOffset.UtcNow;
        if (!OperatingSystem.IsWindows())
        {
            return Failure(packageKey, "WINDOWS_REQUIRED", "Package removal is only available on Windows.", startedAt);
        }

        if (!PackageRemovalService.IsSupportedTarget(packageKey))
        {
            return Failure(
                packageKey,
                "TARGET_NOT_ALLOWED",
                "Complete removal is limited to Solitaire, Clipchamp, and Bing News.",
                startedAt);
        }

        string pipeName = $"WindowsUtility.Remove.{Environment.ProcessId}.{Guid.NewGuid():N}";
        using var pipe = new NamedPipeServerStream(
            pipeName,
            PipeDirection.In,
            1,
            PipeTransmissionMode.Byte,
            PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);

        _writeNotification(
            "packages.remove.progress",
            new PackageRemovalProgressDto
            {
                PackageKey = packageKey,
                Phase = "awaitingElevation",
                StepIndex = 0,
                Message = "Waiting for administrator approval…",
            });

        Process? elevatedProcess;
        try
        {
            elevatedProcess = Process.Start(CreateElevatedStartInfo(packageKey, pipeName));
        }
        catch (Win32Exception ex) when (ex.NativeErrorCode == ErrorCancelled)
        {
            return new PackageRemovalResponseDto
            {
                PackageKey = packageKey,
                Cancelled = true,
                Outcome = "cancelled",
                Message = "Administrator approval was declined. No removal steps were started.",
                FailureCode = "UAC_CANCELLED",
                StartedAtUtc = startedAt,
                CompletedAtUtc = DateTimeOffset.UtcNow,
            };
        }
        catch (Exception ex)
        {
            return Failure(packageKey, "ELEVATION_FAILED", ex.Message, startedAt);
        }

        if (elevatedProcess is null)
        {
            return Failure(packageKey, "ELEVATION_FAILED", "Windows did not start the elevated helper.", startedAt);
        }

        using (elevatedProcess)
        using (var connectTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(45)))
        {
            try
            {
                pipe.WaitForConnectionAsync(connectTimeout.Token).GetAwaiter().GetResult();
            }
            catch (OperationCanceledException)
            {
                TryKill(elevatedProcess);
                return Failure(
                    packageKey,
                    "ELEVATED_HELPER_TIMEOUT",
                    "The elevated helper did not connect after approval.",
                    startedAt);
            }
            catch (Exception ex)
            {
                TryKill(elevatedProcess);
                return Failure(packageKey, "ELEVATED_HELPER_FAILED", ex.Message, startedAt);
            }

            using var reader = new StreamReader(pipe);
            PackageRemovalResponseDto? result = null;
            string? line;
            while ((line = reader.ReadLine()) is not null)
            {
                if (string.IsNullOrWhiteSpace(line))
                {
                    continue;
                }

                try
                {
                    ElevatedPipeMessageDto? message = JsonSerializer.Deserialize(
                        line,
                        AppJsonContext.Default.ElevatedPipeMessageDto);
                    if (message?.Kind == "progress" && message.Progress is not null)
                    {
                        _writeNotification("packages.remove.progress", message.Progress);
                    }
                    else if (message?.Kind == "result" && message.Result is not null)
                    {
                        result = message.Result;
                    }
                }
                catch (JsonException)
                {
                    // A malformed helper line is ignored; absence of a final result is reported below.
                }
            }

            elevatedProcess.WaitForExit(5000);
            return result ?? Failure(
                packageKey,
                "ELEVATED_HELPER_EXITED",
                $"The elevated helper exited without a result (exit code {ReadExitCode(elevatedProcess)}).",
                startedAt);
        }
    }

    public static int RunElevatedHelper(string packageKey, string pipeName)
    {
        if (string.IsNullOrWhiteSpace(pipeName) ||
            pipeName.Length > 200 ||
            pipeName.IndexOfAny(['\\', '/']) >= 0)
        {
            return 2;
        }

        try
        {
            using var pipe = new NamedPipeClientStream(
                ".",
                pipeName,
                PipeDirection.Out,
                PipeOptions.None);
            pipe.Connect(30000);
            using var writer = new StreamWriter(pipe) { AutoFlush = true };
            var removalService = new PackageRemovalService();
            PackageRemovalResponseDto result = removalService.Execute(
                packageKey,
                progress => WritePipeMessage(
                    writer,
                    new ElevatedPipeMessageDto { Kind = "progress", Progress = progress }));
            WritePipeMessage(
                writer,
                new ElevatedPipeMessageDto { Kind = "result", Result = result });
            return result.Succeeded ? 0 : 1;
        }
        catch
        {
            return 3;
        }
    }

    private static ProcessStartInfo CreateElevatedStartInfo(string packageKey, string pipeName)
    {
        string processPath = Environment.ProcessPath
            ?? throw new InvalidOperationException("The engine executable path is unavailable.");
        var startInfo = new ProcessStartInfo
        {
            FileName = processPath,
            UseShellExecute = true,
            Verb = "runas",
            WindowStyle = ProcessWindowStyle.Hidden,
        };

        if (Path.GetFileNameWithoutExtension(processPath).Equals("dotnet", StringComparison.OrdinalIgnoreCase))
        {
            string entryAssemblyName = System.Reflection.Assembly.GetEntryAssembly()?.GetName().Name ?? "";
            string assemblyPath = Path.Combine(AppContext.BaseDirectory, $"{entryAssemblyName}.dll");
            if (string.IsNullOrWhiteSpace(entryAssemblyName) || !File.Exists(assemblyPath))
            {
                throw new InvalidOperationException("The managed engine assembly path is unavailable.");
            }

            startInfo.ArgumentList.Add(assemblyPath);
        }

        startInfo.ArgumentList.Add("--elevated-remove");
        startInfo.ArgumentList.Add(packageKey);
        startInfo.ArgumentList.Add("--pipe");
        startInfo.ArgumentList.Add(pipeName);
        startInfo.ArgumentList.Add("--parent-pid");
        startInfo.ArgumentList.Add(Environment.ProcessId.ToString(System.Globalization.CultureInfo.InvariantCulture));
        return startInfo;
    }

    private static void WritePipeMessage(StreamWriter writer, ElevatedPipeMessageDto message)
    {
        string json = JsonSerializer.Serialize(message, AppJsonContext.Default.ElevatedPipeMessageDto);
        writer.WriteLine(json);
    }

    private static PackageRemovalResponseDto Failure(
        string packageKey,
        string code,
        string message,
        DateTimeOffset startedAt)
    {
        return new PackageRemovalResponseDto
        {
            PackageKey = packageKey,
            Outcome = "failed",
            Message = message,
            FailureCode = code,
            StartedAtUtc = startedAt,
            CompletedAtUtc = DateTimeOffset.UtcNow,
        };
    }

    private static void TryKill(Process process)
    {
        try
        {
            if (!process.HasExited)
            {
                process.Kill(entireProcessTree: true);
            }
        }
        catch
        {
        }
    }

    private static int ReadExitCode(Process process)
    {
        try
        {
            return process.HasExited ? process.ExitCode : -1;
        }
        catch
        {
            return -1;
        }
    }
}
