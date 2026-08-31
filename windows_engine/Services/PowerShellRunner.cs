using System.Diagnostics;

namespace WindowsEngine.Services;

internal static class PowerShellRunner
{
    public static string Run(
        string script,
        IReadOnlyDictionary<string, string>? environment = null,
        TimeSpan? timeout = null,
        Action<TimeSpan>? onWaiting = null)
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

        process.StartInfo.ArgumentList.Add("-NoLogo");
        process.StartInfo.ArgumentList.Add("-NoProfile");
        process.StartInfo.ArgumentList.Add("-NonInteractive");
        process.StartInfo.ArgumentList.Add("-ExecutionPolicy");
        process.StartInfo.ArgumentList.Add("Bypass");
        process.StartInfo.ArgumentList.Add("-Command");
        process.StartInfo.ArgumentList.Add(script);

        if (environment is not null)
        {
            foreach ((string key, string value) in environment)
            {
                process.StartInfo.Environment[key] = value;
            }
        }

        process.Start();
        Task<string> stdoutTask = process.StandardOutput.ReadToEndAsync();
        Task<string> stderrTask = process.StandardError.ReadToEndAsync();

        TimeSpan effectiveTimeout = timeout ?? TimeSpan.FromMinutes(2);
        Stopwatch stopwatch = Stopwatch.StartNew();
        TimeSpan nextProgressAt = TimeSpan.FromSeconds(5);
        while (!process.WaitForExit(1000))
        {
            if (stopwatch.Elapsed >= effectiveTimeout)
            {
                try
                {
                    process.Kill(entireProcessTree: true);
                }
                catch
                {
                }

                throw new TimeoutException(
                    $"PowerShell did not complete within {effectiveTimeout.TotalSeconds:0.#} seconds.");
            }

            if (onWaiting is not null && stopwatch.Elapsed >= nextProgressAt)
            {
                try
                {
                    onWaiting(stopwatch.Elapsed);
                }
                catch
                {
                    try
                    {
                        process.Kill(entireProcessTree: true);
                    }
                    catch
                    {
                    }

                    throw;
                }

                nextProgressAt += TimeSpan.FromSeconds(5);
            }
        }

        Task.WaitAll(stdoutTask, stderrTask);
        string stdout = stdoutTask.Result.Trim();
        string stderr = stderrTask.Result.Trim();

        if (process.ExitCode != 0)
        {
            string message = string.IsNullOrWhiteSpace(stderr) ? stdout : stderr;
            throw new InvalidOperationException(
                string.IsNullOrWhiteSpace(message)
                    ? $"PowerShell exited with code {process.ExitCode}."
                    : message);
        }

        return stdout;
    }
}
