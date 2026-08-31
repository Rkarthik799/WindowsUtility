using System.Diagnostics;

namespace WindowsEngine.Services;

/// <summary>
/// Ends this headless engine when the process that owns its lifetime disappears.
/// This remains active while the command loop is blocked in a long operation.
/// </summary>
public sealed class ParentProcessMonitor : IDisposable
{
    private readonly CancellationTokenSource _stopping = new();
    private readonly Thread? _thread;

    private ParentProcessMonitor(int? parentProcessId)
    {
        if (parentProcessId is null ||
            parentProcessId <= 0 ||
            parentProcessId == Environment.ProcessId)
        {
            return;
        }

        _thread = new Thread(() => Watch(parentProcessId.Value))
        {
            IsBackground = true,
            Name = "Windows Utility parent-process monitor",
        };
        _thread.Start();
    }

    public static ParentProcessMonitor Start(int? parentProcessId) => new(parentProcessId);

    public void Dispose()
    {
        _stopping.Cancel();
        if (_thread is { IsAlive: true } && _thread != Thread.CurrentThread)
        {
            _thread.Join(TimeSpan.FromSeconds(1));
        }

        _stopping.Dispose();
    }

    private void Watch(int parentProcessId)
    {
        try
        {
            using Process parent = Process.GetProcessById(parentProcessId);
            while (!_stopping.IsCancellationRequested)
            {
                if (parent.WaitForExit(250))
                {
                    ExitBecauseParentEnded();
                    return;
                }
            }
        }
        catch (ArgumentException)
        {
            ExitBecauseParentEnded();
        }
        catch (InvalidOperationException)
        {
            ExitBecauseParentEnded();
        }
        catch (System.ComponentModel.Win32Exception)
        {
            // If the engine cannot retain a usable parent handle, it cannot
            // prove that its owner is still alive. Failing closed prevents an orphan.
            ExitBecauseParentEnded();
        }
    }

    private void ExitBecauseParentEnded()
    {
        if (!_stopping.IsCancellationRequested)
        {
            // Environment.Exit also terminates an engine blocked inside a synchronous
            // filesystem or elevated-operation request, instead of waiting for stdin.
            Environment.Exit(0);
        }
    }
}
