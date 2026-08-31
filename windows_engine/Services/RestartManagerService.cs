using System.Diagnostics;
using System.Runtime.InteropServices;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

internal static class RestartManagerService
{
    private const int ErrorMoreData = 234;
    private const int MaxAppName = 255;
    private const int MaxServiceName = 63;

    public static List<LockingProcessDto> GetLockingProcesses(string path)
    {
        if (!OperatingSystem.IsWindows())
        {
            return [];
        }

        uint handle = 0;
        string sessionKey = Guid.NewGuid().ToString("N");
        int startResult = RmStartSession(out handle, 0, sessionKey);
        if (startResult != 0)
        {
            Trace($"RmStartSession={startResult}");
            return [];
        }

        try
        {
            string[] resources = [path];
            int registerResult = RmRegisterResources(
                handle,
                (uint)resources.Length,
                resources,
                0,
                null,
                0,
                null);
            if (registerResult != 0)
            {
                Trace($"RmRegisterResources={registerResult}");
                return [];
            }

            uint processInfoNeeded = 0;
            uint processInfoCount = 0;
            uint rebootReasons = 0;
            int listResult = RmGetList(
                handle,
                out processInfoNeeded,
                ref processInfoCount,
                null,
                ref rebootReasons);
            if (listResult != ErrorMoreData || processInfoNeeded == 0)
            {
                Trace($"RmGetList(size)={listResult}, needed={processInfoNeeded}");
                return [];
            }

            var processInfo = new RmProcessInfo[processInfoNeeded];
            processInfoCount = processInfoNeeded;
            listResult = RmGetList(
                handle,
                out processInfoNeeded,
                ref processInfoCount,
                processInfo,
                ref rebootReasons);
            if (listResult != 0)
            {
                Trace($"RmGetList(data)={listResult}, needed={processInfoNeeded}, count={processInfoCount}");
                return [];
            }

            var results = new List<LockingProcessDto>();
            for (int index = 0; index < processInfoCount; index++)
            {
                RmProcessInfo item = processInfo[index];
                int pid = item.Process.ProcessId;
                string processName = ReadProcessName(pid);
                results.Add(new LockingProcessDto
                {
                    Pid = pid,
                    Name = processName,
                    DisplayName = string.IsNullOrWhiteSpace(item.ApplicationName)
                        ? processName
                        : item.ApplicationName,
                    ServiceName = item.ServiceShortName ?? "",
                });
            }

            return results
                .GroupBy(process => process.Pid)
                .Select(group => group.First())
                .OrderBy(process => process.DisplayName, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }
        finally
        {
            RmEndSession(handle);
        }
    }

    private static string ReadProcessName(int pid)
    {
        try
        {
            using Process process = Process.GetProcessById(pid);
            return process.ProcessName;
        }
        catch
        {
            return pid > 0 ? $"Process {pid}" : "Unknown process";
        }
    }

    private static void Trace(string message)
    {
        if (Environment.GetEnvironmentVariable("WINDOWS_UTILITY_DIAG_LOCKS") == "1")
        {
            Console.Error.WriteLine($"RestartManager: {message}");
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RmUniqueProcess
    {
        public int ProcessId;
        public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct RmProcessInfo
    {
        public RmUniqueProcess Process;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = MaxAppName + 1)]
        public string? ApplicationName;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = MaxServiceName + 1)]
        public string? ServiceShortName;

        public uint ApplicationType;
        public uint ApplicationStatus;
        public uint TerminalServicesSessionId;

        [MarshalAs(UnmanagedType.Bool)]
        public bool Restartable;
    }

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmStartSession(out uint sessionHandle, int sessionFlags, string sessionKey);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmRegisterResources(
        uint sessionHandle,
        uint fileCount,
        string[] fileNames,
        uint applicationCount,
        RmUniqueProcess[]? applications,
        uint serviceCount,
        string[]? serviceNames);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmGetList(
        uint sessionHandle,
        out uint processInfoNeeded,
        ref uint processInfo,
        [In, Out] RmProcessInfo[]? affectedApps,
        ref uint rebootReasons);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmEndSession(uint sessionHandle);
}
