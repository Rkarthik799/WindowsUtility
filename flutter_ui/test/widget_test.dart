import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ui/core/app_theme.dart';
import 'package:flutter_ui/models/engine_models.dart';
import 'package:flutter_ui/screens/app_shell.dart';
import 'package:flutter_ui/screens/apps/apps_page.dart';
import 'package:flutter_ui/screens/storage/storage_page.dart';
import 'package:flutter_ui/screens/widgets/common.dart';
import 'package:flutter_ui/services/engine_service.dart';

void main() {
  test('byte formatter uses readable binary units', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(1536), '1.50 KB');
    expect(formatBytes(1024 * 1024 * 12), '12.0 MB');
  });

  test('fallback package names are human readable', () {
    expect(humanizePackageName('Microsoft.BioEnrollment'), 'Bio Enrollment');
    expect(
      humanizePackageName('Microsoft.CredentialDialogHost'),
      'Credential Dialog Host',
    );
    expect(
      humanizePackageName('Microsoft.NET.Native.Runtime.2.2'),
      'NET Native Runtime',
    );
    expect(
      humanizePackageName('Microsoft.WindowsAppRuntime.CBS.2'),
      'Windows App Runtime CBS',
    );
    expect(humanizePackageName('Microsoft.VCLibs.140.00'), 'VC Libs');
    const guidPackage = AppPackage(
      packageKey: '1527c705-839a-4832-9118-54d48d6a0c89',
      name: '1527c705-839a-4832-9118-54d48d6a0c89',
      packageFullName: '1527c705-839a-4832-9118-54d48d6a0c89_10.0_neutral',
      packageFamilyName: '1527c705-839a-4832-9118-54d48d6a0c89_family',
      publisher: 'Microsoft',
      version: '10.0',
      installLocation:
          r'C:\Windows\SystemApps\Microsoft.Windows.FilePicker_cw5n1h2txyewy',
      installedForCurrentUser: true,
      provisioned: false,
      scope: 'perUser',
    );
    expect(packageDisplayName(guidPackage), 'Windows File Picker');

    const unresolvedPackage = AppPackage(
      packageKey: '2',
      name: '2',
      packageFullName: '2_1.0_neutral',
      packageFamilyName: '2_family',
      publisher: '',
      version: '1.0',
      installLocation: '',
      installedForCurrentUser: true,
      provisioned: false,
      scope: 'perUser',
    );
    expect(packageDisplayName(unresolvedPackage), 'Windows system component');
  });

  test(
    'package catalog contains friendly runtime dependency metadata',
    () async {
      final catalog = await rootBundle.loadString(
        'assets/package_catalog.json',
      );
      expect(catalog, contains('Microsoft Visual C++ Runtime'));
      expect(catalog, contains('Windows App Runtime 1.6'));
      expect(catalog, contains('.NET Native Runtime 2.2'));
      expect(catalog, contains('Windows App Runtime 1.8'));
      expect(catalog, contains('Windows App Runtime 2 Servicing'));
      expect(catalog, contains('Windows Widgets Runtime'));
    },
  );

  testWidgets('custom treemap renders and supports folder activation', (
    tester,
  ) async {
    ScanNode? opened;
    const nodes = [
      ScanNode(
        id: 'a',
        name: 'Photos',
        path: r'C:\Photos',
        isDirectory: true,
        childrenLoaded: true,
        complete: true,
        sizeBytes: 800,
        fileCount: 4,
        directoryCount: 1,
        childCount: 2,
      ),
      ScanNode(
        id: 'b',
        name: 'Notes.txt',
        path: r'C:\Notes.txt',
        isDirectory: false,
        childrenLoaded: true,
        complete: true,
        sizeBytes: 200,
        fileCount: 1,
        directoryCount: 0,
        childCount: 0,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 600,
            height: 400,
            child: TreemapView(nodes: nodes, onOpen: (node) => opened = node),
          ),
        ),
      ),
    );
    expect(find.byType(CustomPaint), findsWidgets);
    await tester.tapAt(const Offset(100, 100));
    expect(opened?.id, 'a');
  });

  testWidgets('feature state remains mounted while navigating', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final engine = EngineService();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: AppShell(engine: engine),
      ),
    );
    await tester.pump();

    expect(find.byType(StoragePage, skipOffstage: false), findsNothing);
    await tester.tap(find.text('Storage'));
    await tester.pump();
    expect(find.byType(StoragePage, skipOffstage: false), findsOneWidget);
    final storageState = tester.state(find.byType(StoragePage));

    await tester.tap(find.text('Overview'));
    await tester.pump();
    expect(find.byType(StoragePage, skipOffstage: false), findsOneWidget);
    expect(
      tester.state(find.byType(StoragePage, skipOffstage: false)),
      same(storageState),
    );
  });

  testWidgets('list tiles render on card surfaces without framework errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: SurfaceCard(
            child: ExpansionTile(
              title: Text('Package'),
              children: [ListTile(title: Text('Details'))],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('shell remains usable at 100, 125, and 150 percent layouts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    const logicalSizes = [Size(1280, 720), Size(1024, 576), Size(854, 480)];
    for (final size in logicalSizes) {
      tester.view.physicalSize = size;
      final engine = EngineService();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: AppShell(engine: engine),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Overview at $size');

      for (final icon in [
        Icons.space_dashboard_outlined,
        Icons.widgets_outlined,
        Icons.shield_outlined,
        Icons.grid_view_rounded,
      ]) {
        await tester.tap(find.byIcon(icon).first);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$icon at $size');
      }
      await engine.close();
    }
  });
}
