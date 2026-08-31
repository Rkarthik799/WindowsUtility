using System.Text.Json.Serialization;

namespace WindowsEngine.Models;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(EngineReadyNotificationDto))]
[JsonSerializable(typeof(ScanCompletedNotificationDto))]
[JsonSerializable(typeof(ScanFailedNotificationDto))]
[JsonSerializable(typeof(ScanNodeUpdatedNotificationDto))]
[JsonSerializable(typeof(ScanProgressNotificationDto))]
[JsonSerializable(typeof(ProtocolHelloResponseDto))]
[JsonSerializable(typeof(PingResponseDto))]
[JsonSerializable(typeof(AcceptedResponseDto))]
[JsonSerializable(typeof(VolumeListResponseDto))]
[JsonSerializable(typeof(ScanStartResponseDto))]
[JsonSerializable(typeof(ScanCancelResponseDto))]
[JsonSerializable(typeof(ScanChildrenResponseDto))]
[JsonSerializable(typeof(AppPackageDto))]
[JsonSerializable(typeof(PackageInventoryResponseDto))]
[JsonSerializable(typeof(PackageRemovalStepDto))]
[JsonSerializable(typeof(PackageRemovalProgressDto))]
[JsonSerializable(typeof(PackageRemovalResponseDto))]
[JsonSerializable(typeof(ElevatedPipeMessageDto))]
[JsonSerializable(typeof(LockingProcessDto))]
[JsonSerializable(typeof(SecureDeleteFileDto))]
[JsonSerializable(typeof(SecureDeleteInspectResponseDto))]
[JsonSerializable(typeof(SecureDeleteProgressDto))]
[JsonSerializable(typeof(SecureDeleteFileResultDto))]
[JsonSerializable(typeof(SecureDeleteResponseDto))]
[JsonSerializable(typeof(DropTargetResponseDto))]
[JsonSerializable(typeof(FilesDroppedNotificationDto))]
public partial class AppJsonContext : JsonSerializerContext
{
}
