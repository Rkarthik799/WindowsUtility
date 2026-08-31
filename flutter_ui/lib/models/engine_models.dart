class VolumeInfo {
  const VolumeInfo({
    required this.rootPath,
    required this.label,
    required this.driveType,
    required this.ready,
    this.totalBytes,
    this.freeBytes,
  });
  final String rootPath;
  final String label;
  final String driveType;
  final bool ready;
  final int? totalBytes;
  final int? freeBytes;

  factory VolumeInfo.fromJson(Map<String, dynamic> json) => VolumeInfo(
    rootPath: json['rootPath'] as String? ?? '',
    label: json['label'] as String? ?? '',
    driveType: json['driveType'] as String? ?? '',
    ready: json['ready'] as bool? ?? false,
    totalBytes: (json['totalBytes'] as num?)?.toInt(),
    freeBytes: (json['freeBytes'] as num?)?.toInt(),
  );
}

class ScanNode {
  const ScanNode({
    required this.id,
    this.parentId,
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.childrenLoaded,
    required this.complete,
    required this.sizeBytes,
    required this.fileCount,
    required this.directoryCount,
    required this.childCount,
  });
  final String id;
  final String? parentId;
  final String name;
  final String path;
  final bool isDirectory;
  final bool childrenLoaded;
  final bool complete;
  final int sizeBytes;
  final int fileCount;
  final int directoryCount;
  final int childCount;

  factory ScanNode.fromJson(Map<String, dynamic> json) => ScanNode(
    id: json['id'] as String? ?? '',
    parentId: json['parentId'] as String?,
    name: json['name'] as String? ?? 'Unknown',
    path: json['path'] as String? ?? '',
    isDirectory: json['isDirectory'] as bool? ?? false,
    childrenLoaded: json['childrenLoaded'] as bool? ?? false,
    complete: json['complete'] as bool? ?? false,
    sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
    fileCount: (json['fileCount'] as num?)?.toInt() ?? 0,
    directoryCount: (json['directoryCount'] as num?)?.toInt() ?? 0,
    childCount: (json['childCount'] as num?)?.toInt() ?? 0,
  );
}

class AppPackage {
  const AppPackage({
    required this.packageKey,
    required this.name,
    required this.packageFullName,
    required this.packageFamilyName,
    required this.publisher,
    required this.version,
    required this.installLocation,
    required this.installedForCurrentUser,
    required this.provisioned,
    required this.scope,
  });
  final String packageKey;
  final String name;
  final String packageFullName;
  final String packageFamilyName;
  final String publisher;
  final String version;
  final String installLocation;
  final bool installedForCurrentUser;
  final bool provisioned;
  final String scope;

  factory AppPackage.fromJson(Map<String, dynamic> json) => AppPackage(
    packageKey: json['packageKey'] as String? ?? '',
    name: json['name'] as String? ?? '',
    packageFullName: json['packageFullName'] as String? ?? '',
    packageFamilyName: json['packageFamilyName'] as String? ?? '',
    publisher: json['publisher'] as String? ?? '',
    version: json['version'] as String? ?? '',
    installLocation: json['installLocation'] as String? ?? '',
    installedForCurrentUser: json['installedForCurrentUser'] as bool? ?? false,
    provisioned: json['provisioned'] as bool? ?? false,
    scope: json['scope'] as String? ?? 'unknown',
  );
}

class PackageMetadata {
  const PackageMetadata({
    required this.match,
    required this.displayName,
    required this.description,
    required this.icon,
    required this.completeRemovalSupported,
  });
  final String match;
  final String displayName;
  final String description;
  final String icon;
  final bool completeRemovalSupported;

  factory PackageMetadata.fromJson(Map<String, dynamic> json) =>
      PackageMetadata(
        match: json['match'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        description: json['description'] as String? ?? '',
        icon: json['icon'] as String? ?? 'app',
        completeRemovalSupported:
            json['completeRemovalSupported'] as bool? ?? false,
      );
}

String formatBytes(num? bytes) {
  if (bytes == null) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final decimals = value >= 100 || unit == 0
      ? 0
      : value >= 10
      ? 1
      : 2;
  return '${value.toStringAsFixed(decimals)} ${units[unit]}';
}
