using System.Collections.Concurrent;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using WindowsEngine.Models;

namespace WindowsEngine.Services;

public sealed unsafe class ExternalFileDropService : IDisposable
{
    private const int S_OK = 0;
    private const uint DROPEFFECT_COPY = 1;
    private const short CF_HDROP = 15;
    private const int DVASPECT_CONTENT = 1;
    private const int TYMED_HGLOBAL = 1;
    private const uint WM_STOP = 0x8554;
    private const int DRAGDROP_E_ALREADYREGISTERED = unchecked((int)0x80040101);

    private static readonly Guid IUnknownId = new("00000000-0000-0000-C000-000000000046");
    private static readonly Guid DropTargetId = new("00000122-0000-0000-C000-000000000046");
    private static readonly ConcurrentDictionary<nint, TargetState> Targets = new();
    private static readonly nint TargetVTable = CreateVTable();

    private readonly Action<string, object?> _notify;
    private readonly object _gate = new();
    private Thread? _thread;
    private uint _threadId;
    private nint _window;
    private ManualResetEventSlim? _started;
    private DropTargetResponseDto? _startResult;
    private bool _disposed;

    public ExternalFileDropService(Action<string, object?> notify) => _notify = notify;

    public DropTargetResponseDto Enable(int uiPid)
    {
        lock (_gate)
        {
            if (_disposed)
            {
                return Failure("DROP_TARGET_DISPOSED", "The Explorer drop target is no longer available.");
            }

            nint window = FindMainWindow(uiPid);
            if (window == 0)
            {
                return Failure("UI_WINDOW_NOT_FOUND", "The Flutter window could not be found. Open Shred and try again.");
            }

            if (_thread is { IsAlive: true } && _window == window)
            {
                return new() { Enabled = true, Message = "Explorer drag-and-drop is ready." };
            }

            StopLocked();
            _window = window;
            _started = new(false);
            _startResult = null;
            _thread = new Thread(() => Run(window))
            {
                IsBackground = true,
                Name = "Windows Utility OLE drop target",
            };
#pragma warning disable CA1416 // This executable is Windows-only.
            _thread.SetApartmentState(ApartmentState.STA);
#pragma warning restore CA1416
            _thread.Start();

            if (!_started.Wait(TimeSpan.FromSeconds(4)))
            {
                StopLocked();
                return Failure("DROP_TARGET_TIMEOUT", "Windows did not initialize Explorer drag-and-drop in time.");
            }

            return _startResult ?? Failure("DROP_TARGET_FAILED", "Explorer drag-and-drop could not be initialized.");
        }
    }

    public DropTargetResponseDto Disable()
    {
        lock (_gate)
        {
            StopLocked();
            return new() { Enabled = false, Message = "Explorer drag-and-drop is disabled." };
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = true;
            StopLocked();
        }
    }

    private void Run(nint window)
    {
        _threadId = GetCurrentThreadId();
        int initialized = OleInitialize(0);
        if (initialized < 0)
        {
            _startResult = Failure("OLE_INITIALIZATION_FAILED", $"Windows OLE initialization failed (0x{initialized:X8}).");
            _started?.Set();
            return;
        }

        nint target = CreateTarget(paths =>
        {
            if (paths.Count > 0)
            {
                _notify("secureDelete.filesDropped", new FilesDroppedNotificationDto { Paths = paths });
            }
        });
        bool registered = false;
        try
        {
            int result = RegisterDragDrop(window, target);
            registered = result == S_OK;
            _startResult = result switch
            {
                S_OK => new() { Enabled = true, Message = "Drop files from Explorer onto the Windows Utility window." },
                DRAGDROP_E_ALREADYREGISTERED => Failure("DROP_TARGET_ALREADY_REGISTERED", "Another component already owns drag-and-drop for this window."),
                _ => Failure("DROP_TARGET_REGISTRATION_FAILED", $"Windows rejected the Explorer drop target (0x{result:X8})."),
            };
            _started?.Set();
            if (!registered) return;

            while (GetMessage(out Message message, 0, 0, 0) > 0)
            {
                if (message.MessageId == WM_STOP) break;
                TranslateMessage(in message);
                DispatchMessage(in message);
            }
        }
        finally
        {
            if (registered) RevokeDragDrop(window);
            ReleaseReference(target);
            OleUninitialize();
            _threadId = 0;
        }
    }

    private void StopLocked()
    {
        Thread? thread = _thread;
        if (thread is { IsAlive: true } && _threadId != 0)
        {
            PostThreadMessage(_threadId, WM_STOP, 0, 0);
            thread.Join(TimeSpan.FromSeconds(2));
        }

        _started?.Dispose();
        _started = null;
        _thread = null;
        _threadId = 0;
        _window = 0;
    }

    private static DropTargetResponseDto Failure(string code, string message) =>
        new() { Enabled = false, FailureCode = code, Message = message };

    private static nint FindMainWindow(int processId)
    {
        nint best = 0;
        EnumWindows((window, _) =>
        {
            GetWindowThreadProcessId(window, out uint ownerPid);
            if (ownerPid != (uint)processId || !IsWindowVisible(window) || GetWindow(window, 4) != 0) return true;
            best = window;
            return false;
        }, 0);
        return best;
    }

    private static nint CreateTarget(Action<List<string>> onDrop)
    {
        nint instance = (nint)NativeMemory.AllocZeroed((nuint)IntPtr.Size);
        *(nint*)instance = TargetVTable;
        Targets[instance] = new TargetState(onDrop);
        return instance;
    }

    private static nint CreateVTable()
    {
        nint* table = (nint*)NativeMemory.Alloc((nuint)(7 * IntPtr.Size));
        table[0] = (nint)(delegate* unmanaged[Stdcall]<nint, Guid*, nint*, int>)&QueryInterface;
        table[1] = (nint)(delegate* unmanaged[Stdcall]<nint, uint>)&AddRef;
        table[2] = (nint)(delegate* unmanaged[Stdcall]<nint, uint>)&Release;
        table[3] = (nint)(delegate* unmanaged[Stdcall]<nint, nint, uint, Point, uint*, int>)&DragEnter;
        table[4] = (nint)(delegate* unmanaged[Stdcall]<nint, uint, Point, uint*, int>)&DragOver;
        table[5] = (nint)(delegate* unmanaged[Stdcall]<nint, int>)&DragLeave;
        table[6] = (nint)(delegate* unmanaged[Stdcall]<nint, nint, uint, Point, uint*, int>)&Drop;
        return (nint)table;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int QueryInterface(nint self, Guid* id, nint* result)
    {
        if (result == null || id == null) return unchecked((int)0x80004003);
        if (*id == IUnknownId || *id == DropTargetId)
        {
            *result = self;
            AddReference(self);
            return S_OK;
        }

        *result = 0;
        return unchecked((int)0x80004002);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static uint AddRef(nint self) => AddReference(self);

    private static uint AddReference(nint self) => Targets.TryGetValue(self, out TargetState? state)
        ? (uint)Interlocked.Increment(ref state.ReferenceCount)
        : 0;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static uint Release(nint self) => ReleaseReference(self);

    private static uint ReleaseReference(nint self)
    {
        if (!Targets.TryGetValue(self, out TargetState? state)) return 0;
        int count = Interlocked.Decrement(ref state.ReferenceCount);
        if (count == 0 && Targets.TryRemove(self, out _)) NativeMemory.Free((void*)self);
        return (uint)Math.Max(count, 0);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int DragEnter(nint self, nint dataObject, uint keyState, Point point, uint* effect)
    {
        SetDropEffect(dataObject, effect);
        return S_OK;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int DragOver(nint self, uint keyState, Point point, uint* effect)
    {
        if (effect != null) *effect &= DROPEFFECT_COPY;
        return S_OK;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int DragLeave(nint self) => S_OK;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static int Drop(nint self, nint dataObject, uint keyState, Point point, uint* effect)
    {
        List<string> paths = ReadPaths(dataObject);
        if (paths.Count > 0 && Targets.TryGetValue(self, out TargetState? state))
        {
            try { state.OnDrop(paths); } catch { }
        }

        if (effect != null) *effect = paths.Count > 0 ? DROPEFFECT_COPY : 0;
        return S_OK;
    }

    private static void SetDropEffect(nint dataObject, uint* effect)
    {
        if (effect == null || dataObject == 0) return;
        FormatEtc format = FileDropFormat();
        nint* vtable = *(nint**)dataObject;
        var query = (delegate* unmanaged[Stdcall]<nint, FormatEtc*, int>)vtable[5];
        *effect = query(dataObject, &format) == S_OK ? (*effect & DROPEFFECT_COPY) : 0;
    }

    private static List<string> ReadPaths(nint dataObject)
    {
        var paths = new List<string>();
        if (dataObject == 0) return paths;

        FormatEtc format = FileDropFormat();
        StgMedium medium = default;
        nint* vtable = *(nint**)dataObject;
        var getData = (delegate* unmanaged[Stdcall]<nint, FormatEtc*, StgMedium*, int>)vtable[3];
        if (getData(dataObject, &format, &medium) != S_OK) return paths;

        try
        {
            nint drop = medium.UnionMember;
            if (drop == 0) return paths;
            uint count = DragQueryFile(drop, uint.MaxValue, null, 0);
            for (uint index = 0; index < count; index++)
            {
                uint length = DragQueryFile(drop, index, null, 0);
                char[] buffer = new char[length + 1];
                fixed (char* pointer = buffer)
                {
                    if (DragQueryFile(drop, index, pointer, (uint)buffer.Length) > 0)
                        paths.Add(new string(pointer));
                }
            }
        }
        finally { ReleaseStgMedium(in medium); }

        return paths;
    }

    private static FormatEtc FileDropFormat() => new()
    {
        Format = CF_HDROP,
        Aspect = DVASPECT_CONTENT,
        Index = -1,
        Medium = TYMED_HGLOBAL,
    };

    [StructLayout(LayoutKind.Sequential)] private struct Point { public int X; public int Y; }
    [StructLayout(LayoutKind.Sequential)] private struct FormatEtc
    {
        public short Format; public nint TargetDevice; public int Aspect; public int Index; public int Medium;
    }
    [StructLayout(LayoutKind.Sequential)] private struct StgMedium
    {
        public int Medium; public nint UnionMember; public nint ReleaseUnknown;
    }
    [StructLayout(LayoutKind.Sequential)] private struct Message
    {
        public nint Window; public uint MessageId; public nuint WParam; public nint LParam;
        public uint Time; public Point Point; public uint Private;
    }

    private sealed class TargetState(Action<List<string>> onDrop)
    {
        public Action<List<string>> OnDrop { get; } = onDrop;
        public int ReferenceCount = 1;
    }

    private delegate bool EnumWindowsCallback(nint window, nint parameter);
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumWindows(EnumWindowsCallback callback, nint parameter);
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")] private static extern nint GetWindow(nint window, uint command);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out uint processId);
    [DllImport("user32.dll")] private static extern int GetMessage(out Message message, nint window, uint minimum, uint maximum);
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool TranslateMessage(in Message message);
    [DllImport("user32.dll")] private static extern nint DispatchMessage(in Message message);
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostThreadMessage(uint threadId, uint message, nuint wParam, nint lParam);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern uint DragQueryFile(nint drop, uint file, char* buffer, uint characters);
    [DllImport("ole32.dll")] private static extern int OleInitialize(nint reserved);
    [DllImport("ole32.dll")] private static extern void OleUninitialize();
    [DllImport("ole32.dll")] private static extern int RegisterDragDrop(nint window, nint dropTarget);
    [DllImport("ole32.dll")] private static extern int RevokeDragDrop(nint window);
    [DllImport("ole32.dll")] private static extern void ReleaseStgMedium(in StgMedium medium);
}
