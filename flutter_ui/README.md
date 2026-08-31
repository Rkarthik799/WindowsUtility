# Luma Windows client

Flutter owns the full consumer interface and starts the headless .NET engine as
its child. The client performs no filesystem enumeration, AppX calls, privileged
operations, native platform-channel work, or HTTP listening.

## Development

From the repository root:

```powershell
dotnet build windows_engine/windows_engine.csproj
cd flutter_ui
flutter pub get
flutter run -d windows
```

The client first looks for a published `windows_engine.exe` beside the Flutter
executable (or in an adjacent `engine` folder), then in the repository's .NET
build outputs. A clean development checkout falls back to `dotnet run`.

For the three-second release startup gate, publish the NativeAOT engine and copy
it beside the packaged Flutter executable as described in the root README.
