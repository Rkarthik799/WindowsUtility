using System.Reflection;
using System.Text;
using System.Text.Json;
using WindowsEngine.Models;
using WindowsEngine.Services;

const string JsonRpcVersion = "2.0";
const string ProtocolVersion = "1.0";
const string EngineName = "Windows Utility Engine";

string[] commandLineArguments = args.ToArray();
int? parentProcessId = TryGetArgumentValue(commandLineArguments, "--parent-pid", out string? parentPidText) &&
    int.TryParse(parentPidText, out int parsedParentPid)
        ? parsedParentPid
        : null;
using var parentProcessMonitor = ParentProcessMonitor.Start(parentProcessId);

if (TryGetArgumentValue(commandLineArguments, "--elevated-remove", out string? removalPackageKey) &&
    TryGetArgumentValue(commandLineArguments, "--pipe", out string? removalPipeName) &&
    !string.IsNullOrWhiteSpace(removalPackageKey) &&
    !string.IsNullOrWhiteSpace(removalPipeName))
{
    Environment.ExitCode = PackageRemovalCoordinator.RunElevatedHelper(
        removalPackageKey,
        removalPipeName);
    return;
}

var scanManager = new DiskScanManager(WriteNotification);
var packageInventoryService = new PackageInventoryService();
var packageRemovalCoordinator = new PackageRemovalCoordinator(WriteNotification);
var secureDeleteService = new SecureDeleteService();
using var externalFileDropService = new ExternalFileDropService(WriteNotification);

Console.OutputEncoding = Encoding.UTF8;
Console.InputEncoding = Encoding.UTF8;

WriteNotification(
    "engine.ready",
    new EngineReadyNotificationDto
    {
        ProtocolVersion = ProtocolVersion,
        Engine = EngineName,
        Pid = Environment.ProcessId,
        Transport = "stdio-json-rpc",
    });

string? line;
while ((line = Console.ReadLine()) is not null)
{
    if (string.IsNullOrWhiteSpace(line))
    {
        continue;
    }

    ProcessRequest(line);
}

void ProcessRequest(string line)
{
    JsonElement? requestId = null;

    try
    {
        using JsonDocument document = JsonDocument.Parse(line);
        JsonElement root = document.RootElement;

        if (root.ValueKind != JsonValueKind.Object)
        {
            WriteError(null, "-32600", "Request must be a JSON object.");
            return;
        }

        if (root.TryGetProperty("id", out JsonElement id))
        {
            requestId = id.Clone();
        }

        string? method = root.TryGetProperty("method", out JsonElement methodElement)
            ? methodElement.GetString()
            : null;

        JsonElement paramsElement = root.TryGetProperty("params", out JsonElement requestParams)
            ? requestParams
            : default;

        if (string.IsNullOrWhiteSpace(method))
        {
            WriteError(requestId, "-32600", "Request method is required.");
            return;
        }

        switch (method)
        {
            case "protocol.hello":
                WriteSuccess(
                    requestId,
                    new ProtocolHelloResponseDto
                    {
                        ProtocolVersion = ProtocolVersion,
                        Engine = new EngineInfoDto
                        {
                            Name = EngineName,
                            Version = GetEngineVersion(),
                            Pid = Environment.ProcessId,
                            Elevated = false,
                            Transport = "stdio-json-rpc",
                        },
                        Capabilities = new[]
                        {
                            "protocol.hello",
                            "ping",
                            "engine.shutdown",
                            "scan.volumes",
                            "scan.start",
                            "scan.cancel",
                            "scan.children",
                            "packages.list",
                            "packages.remove",
                            "secureDelete.dropTarget.enable",
                            "secureDelete.dropTarget.disable",
                            "secureDelete.inspect",
                            "secureDelete.start",
                        },
                    });
                break;

            case "ping":
                WriteSuccess(
                    requestId,
                    new PingResponseDto
                    {
                        Message = "pong",
                        ProtocolVersion = ProtocolVersion,
                        Engine = EngineName,
                        Pid = Environment.ProcessId,
                    });
                break;

            case "engine.shutdown":
                WriteSuccess(requestId, new AcceptedResponseDto { Accepted = true });
                Console.Out.Flush();
                Environment.Exit(0);
                break;

            case "scan.volumes":
                WriteSuccess(
                    requestId,
                    new VolumeListResponseDto
                    {
                        Volumes = scanManager.ListVolumes(),
                    });
                break;

            case "scan.start":
                {
                    string? rootPath = ReadString(paramsElement, "rootPath")
                        ?? ReadString(paramsElement, "volumeRoot")
                        ?? ReadString(paramsElement, "path");

                    if (string.IsNullOrWhiteSpace(rootPath))
                    {
                        WriteError(requestId, "-32602", "scan.start requires rootPath.");
                        return;
                    }

                    ScanStartResult result = scanManager.StartScan(rootPath);
                    WriteSuccess(
                        requestId,
                        new ScanStartResponseDto
                        {
                            ScanId = result.ScanId,
                            RootPath = result.RootPath,
                            RootNode = result.RootNode,
                        });
                }
                break;

            case "scan.cancel":
                {
                    string? scanId = ReadString(paramsElement, "scanId");
                    if (string.IsNullOrWhiteSpace(scanId))
                    {
                        WriteError(requestId, "-32602", "scan.cancel requires scanId.");
                        return;
                    }

                    ScanCancelResult result = scanManager.Cancel(scanId);
                    WriteSuccess(
                        requestId,
                        new ScanCancelResponseDto
                        {
                            ScanId = result.ScanId,
                            Accepted = result.Accepted,
                        });
                }
                break;

            case "scan.children":
                {
                    string? scanId = ReadString(paramsElement, "scanId");
                    string? nodeId = ReadString(paramsElement, "nodeId");
                    int offset = ReadInt(paramsElement, "offset") ?? 0;
                    int limit = ReadInt(paramsElement, "limit") ?? 50;

                    if (string.IsNullOrWhiteSpace(scanId) || string.IsNullOrWhiteSpace(nodeId))
                    {
                        WriteError(requestId, "-32602", "scan.children requires scanId and nodeId.");
                        return;
                    }

                    ScanChildrenResult result = scanManager.GetChildren(scanId, nodeId, offset, limit);
                    WriteSuccess(
                        requestId,
                        new ScanChildrenResponseDto
                        {
                            ScanId = result.ScanId,
                            NodeId = result.NodeId,
                            Complete = result.Complete,
                            Offset = result.Offset,
                            Limit = result.Limit,
                            TotalChildren = result.TotalChildren,
                            HasMore = result.HasMore,
                            Children = result.Children,
                    });
                }
                break;

            case "packages.list":
                WriteSuccess(
                    requestId,
                    packageInventoryService.ListPackages());
                break;

            case "packages.remove":
                {
                    string? packageKey = ReadString(paramsElement, "packageKey");
                    if (string.IsNullOrWhiteSpace(packageKey))
                    {
                        WriteError(requestId, "-32602", "packages.remove requires packageKey.");
                        return;
                    }

                    WriteSuccess(
                        requestId,
                        packageRemovalCoordinator.Remove(packageKey));
                }
                break;

            case "secureDelete.dropTarget.enable":
                {
                    int? uiPid = ReadInt(paramsElement, "uiPid");
                    if (uiPid is null or <= 0)
                    {
                        WriteError(requestId, "-32602", "secureDelete.dropTarget.enable requires uiPid.");
                        return;
                    }

                    WriteSuccess(requestId, externalFileDropService.Enable(uiPid.Value));
                }
                break;

            case "secureDelete.dropTarget.disable":
                WriteSuccess(requestId, externalFileDropService.Disable());
                break;

            case "secureDelete.inspect":
                {
                    List<string> paths = ReadStringArray(paramsElement, "paths");
                    if (paths.Count == 0)
                    {
                        WriteError(requestId, "-32602", "secureDelete.inspect requires at least one path.");
                        return;
                    }

                    WriteSuccess(requestId, secureDeleteService.Inspect(paths));
                }
                break;

            case "secureDelete.start":
                {
                    string? selectionId = ReadString(paramsElement, "selectionId");
                    string? confirmation = ReadString(paramsElement, "confirmation");
                    if (string.IsNullOrWhiteSpace(selectionId))
                    {
                        WriteError(requestId, "-32602", "secureDelete.start requires selectionId.");
                        return;
                    }

                    WriteSuccess(
                        requestId,
                        secureDeleteService.Start(
                            selectionId,
                            confirmation ?? "",
                            progress => WriteNotification("secureDelete.progress", progress)));
                }
                break;

            default:
                WriteError(requestId, "-32601", $"Unknown method '{method}'.");
                break;
        }
    }
    catch (JsonException ex)
    {
        WriteError(requestId, "-32700", "Invalid JSON.", ex.Message);
    }
    catch (Exception ex)
    {
        WriteError(requestId, "ENGINE_ERROR", "The engine failed while handling the request.", ex.Message);
    }
}

void WriteNotification(string method, object? parameters)
{
    WriteJson(writer =>
    {
        writer.WriteString("jsonrpc", JsonRpcVersion);
        writer.WriteString("method", method);
        writer.WritePropertyName("params");

        WriteJsonValue(writer, parameters);
    });
}

void WriteSuccess(JsonElement? id, object result)
{
    WriteJson(writer =>
    {
        writer.WriteString("jsonrpc", JsonRpcVersion);
        WriteId(writer, id);
        writer.WritePropertyName("result");
        WriteJsonValue(writer, result);
    });
}

void WriteError(JsonElement? id, string code, string message, string? details = null)
{
    WriteJson(writer =>
    {
        writer.WriteString("jsonrpc", JsonRpcVersion);
        WriteId(writer, id);
        writer.WritePropertyName("error");
        writer.WriteStartObject();
        writer.WriteString("code", code);
        writer.WriteString("message", message);
        writer.WriteBoolean("recoverable", true);

        if (!string.IsNullOrWhiteSpace(details))
        {
            writer.WriteString("details", details);
        }

        writer.WriteEndObject();
    });
}

static string GetEngineVersion()
{
    Assembly assembly = Assembly.GetExecutingAssembly();
    return assembly.GetName().Version?.ToString() ?? "1.0.0";
}

static void WriteId(Utf8JsonWriter writer, JsonElement? id)
{
    writer.WritePropertyName("id");

    if (id is null)
    {
        writer.WriteNullValue();
        return;
    }

    id.Value.WriteTo(writer);
}

static void WriteJsonValue(Utf8JsonWriter writer, object? value)
{
    if (value is null)
    {
        writer.WriteNullValue();
        return;
    }

    switch (value)
    {
        case EngineReadyNotificationDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.EngineReadyNotificationDto);
            return;
        case ScanCompletedNotificationDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.ScanCompletedNotificationDto);
            return;
        case ScanFailedNotificationDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.ScanFailedNotificationDto);
            return;
        case ScanNodeUpdatedNotificationDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.ScanNodeUpdatedNotificationDto);
            return;
        case ScanProgressNotificationDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.ScanProgressNotificationDto);
            return;
        case ProtocolHelloResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.ProtocolHelloResponseDto);
            return;
        case PingResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.PingResponseDto);
            return;
        case AcceptedResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.AcceptedResponseDto);
            return;
        case VolumeListResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.VolumeListResponseDto);
            return;
        case ScanStartResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.ScanStartResponseDto);
            return;
        case ScanCancelResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.ScanCancelResponseDto);
            return;
        case ScanChildrenResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.ScanChildrenResponseDto);
            return;
        case PackageInventoryResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.PackageInventoryResponseDto);
            return;
        case PackageRemovalProgressDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.PackageRemovalProgressDto);
            return;
        case PackageRemovalResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.PackageRemovalResponseDto);
            return;
        case SecureDeleteInspectResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.SecureDeleteInspectResponseDto);
            return;
        case SecureDeleteProgressDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.SecureDeleteProgressDto);
            return;
        case SecureDeleteResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.SecureDeleteResponseDto);
            return;
        case DropTargetResponseDto response:
            JsonSerializer.Serialize(writer, response, AppJsonContext.Default.DropTargetResponseDto);
            return;
        case FilesDroppedNotificationDto notification:
            JsonSerializer.Serialize(writer, notification, AppJsonContext.Default.FilesDroppedNotificationDto);
            return;
        default:
            throw new InvalidOperationException($"Unsupported JSON payload type '{value.GetType().FullName}'.");
    }
}

void WriteJson(Action<Utf8JsonWriter> writeBody)
{
    lock (Console.Out)
    {
        using MemoryStream stream = new();
        using (Utf8JsonWriter writer = new(stream))
        {
            writer.WriteStartObject();
            writeBody(writer);
            writer.WriteEndObject();
        }

        Console.WriteLine(Encoding.UTF8.GetString(stream.ToArray()));
        Console.Out.Flush();
    }
}

static string? ReadString(JsonElement element, string propertyName)
{
    if (element.ValueKind != JsonValueKind.Object)
    {
        return null;
    }

    return element.TryGetProperty(propertyName, out JsonElement value) ? value.GetString() : null;
}

static int? ReadInt(JsonElement element, string propertyName)
{
    if (element.ValueKind != JsonValueKind.Object)
    {
        return null;
    }

    if (!element.TryGetProperty(propertyName, out JsonElement value))
    {
        return null;
    }

    return value.TryGetInt32(out int result) ? result : null;
}

static List<string> ReadStringArray(JsonElement element, string propertyName)
{
    if (element.ValueKind != JsonValueKind.Object ||
        !element.TryGetProperty(propertyName, out JsonElement value) ||
        value.ValueKind != JsonValueKind.Array)
    {
        return [];
    }

    var values = new List<string>();
    foreach (JsonElement item in value.EnumerateArray())
    {
        if (item.ValueKind == JsonValueKind.String && item.GetString() is { Length: > 0 } text)
        {
            values.Add(text);
        }
    }

    return values;
}

static bool TryGetArgumentValue(string[] arguments, string name, out string? value)
{
    for (int index = 0; index < arguments.Length; index++)
    {
        string argument = arguments[index];

        if (argument.Equals(name, StringComparison.OrdinalIgnoreCase))
        {
            if (index + 1 < arguments.Length)
            {
                value = arguments[index + 1];
                return true;
            }
        }

        string prefix = $"{name}=";
        if (argument.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
        {
            value = argument[prefix.Length..];
            return true;
        }
    }

    value = null;
    return false;
}
