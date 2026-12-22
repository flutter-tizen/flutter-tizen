// Copyright 2022 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';

import 'package:args/command_runner.dart';
import 'package:file/memory.dart';
import 'package:file_testing/file_testing.dart';
import 'package:flutter_tizen/tizen_plugins.dart';
import 'package:flutter_tools/src/base/file_system.dart';
import 'package:flutter_tools/src/build_info.dart';
import 'package:flutter_tools/src/cache.dart';
import 'package:flutter_tools/src/project.dart';
import 'package:flutter_tools/src/runner/flutter_command.dart';
import 'package:yaml/yaml.dart';

import '../src/common.dart';
import '../src/context.dart';
import '../src/test_flutter_command_runner.dart';

enum PluginType {
  none,
  dart,
  dotnet,
  native,
}

typedef Package = ({
  String name,
  PluginType pluginType,
  List<String> dependencies,
  List<String> devDependencies
});

void main() {
  late FileSystem fileSystem;
  late FlutterProject project;

  setUpAll(() {
    Cache.disableLocking();
  });

  setUp(() {
    fileSystem = MemoryFileSystem.test();
    fileSystem.file('lib/main.dart').createSync(recursive: true);
  });

  String snakeToCamel(String snakeCase) {
    final List<String> parts = snakeCase.split('_');
    if (parts.isEmpty) {
      return snakeCase;
    }
    final Iterable<String> capitalizedParts = parts.map((part) {
      if (part.isEmpty) {
        return '';
      }
      return part[0].toUpperCase() + part.substring(1).toLowerCase();
    });

    return capitalizedParts.join();
  }

  String getPubspecString(Package package) {
    final PluginType type = package.pluginType;
    var platformsField = '';
    if (type == PluginType.dart) {
      platformsField = '''
flutter:
  plugin:
    platforms:
      tizen:
        dartPluginClass: ${snakeToCamel(package.name)}
        fileName: ${package.name}.dart
''';
    } else if (type == PluginType.dotnet) {
      platformsField = '''
flutter:
  plugin:
    platforms:
      tizen:
        namespace: ${snakeToCamel(package.name)}
        pluginClass: ${snakeToCamel(package.name)}
        fileName: ${snakeToCamel(package.name)}.csproj
''';
    } else if (type == PluginType.native) {
      platformsField = '''
flutter:
  plugin:
    platforms:
      tizen:
        pluginClass: ${snakeToCamel(package.name)}
        fileName: ${package.name}.h
''';
    }

    return '''
name: ${package.name}
$platformsField
dependencies:
${package.dependencies.map((String d) => '  $d: {path: $d}').join('\n')}
dev_dependencies:
${package.devDependencies.map((String d) => '  $d: {path: $d}').join('\n')}
''';
  }

  /// Source: [writePubspecs] in `package_graph_test.dart`
  void writePubspecs(List<Package> graph) {
    final packageConfigMap = <String, Object?>{'configVersion': 2};
    for (final package in graph) {
      fileSystem.file(fileSystem.path
          .join(package.pluginType != PluginType.none ? package.name : '', 'pubspec.yaml'))
        ..createSync(recursive: true)
        ..writeAsStringSync(getPubspecString(package));
      ((packageConfigMap['packages'] ??= <Object?>[]) as List<Object?>).add(<String, Object?>{
        'name': package.name,
        'rootUri': '../${package.pluginType != PluginType.none ? package.name : ''}',
        'packageUri': 'lib/',
        'languageVersion': '3.7',
      });
    }
    fileSystem.file(fileSystem.path.join('.dart_tool', 'package_config.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(packageConfigMap));
  }

  /// Source: [writePackageGraph] in `package_graph_test.dart`
  void writePackageGraph(List<Package> graph) {
    fileSystem.file(fileSystem.path.join('.dart_tool', 'package_graph.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode(<String, Object?>{
          'configVersion': 1,
          'packages': <Object?>[
            for (final Package package in graph)
              <String, Object?>{
                'name': package.name,
                'dependencies': package.dependencies,
                'devDependencies': package.devDependencies,
              },
          ],
        }),
      );
  }

  /// Source: [validatesComputeTransitiveDependencies] in `package_graph_test.dart`
  Future<void> validatesComputeTransitiveDependencies(
    List<Package> graph,
  ) async {
    writePubspecs(graph);
    writePackageGraph(graph);
  }

  testUsingContext('Does not include dev_dependency Dart plugins in registrant (release)',
      () async {
    final command = _DummyFlutterCommand(buildMode: BuildMode.release);
    final CommandRunner<void> runner = createTestCommandRunner(command);

    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dart_plugin'],
        devDependencies: <String>['some_dev_dart_plugin'],
      ),
      (
        name: 'some_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dev_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);

    await runner.run(<String>['dummy']);

    final File generatedMain = fileSystem.file('tizen/flutter/generated_main.dart');
    expect(generatedMain, exists);

    final String contents = generatedMain.readAsStringSync();
    expect(contents, contains("import 'package:some_dart_plugin/some_dart_plugin.dart';"));
    expect(contents,
        isNot(contains("import 'package:some_dev_dart_plugin/some_dev_dart_plugin.dart';")));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Includes dev_dependency Dart plugins in registrant (debug)', () async {
    final command = _DummyFlutterCommand();
    final CommandRunner<void> runner = createTestCommandRunner(command);

    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dart_plugin'],
        devDependencies: <String>['some_dev_dart_plugin'],
      ),
      (
        name: 'some_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dev_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);

    await runner.run(<String>['dummy']);

    final File generatedMain = fileSystem.file('tizen/flutter/generated_main.dart');
    expect(generatedMain, exists);

    final String contents = generatedMain.readAsStringSync();
    expect(contents, contains("import 'package:some_dart_plugin/some_dart_plugin.dart';"));
    expect(contents, contains("import 'package:some_dev_dart_plugin/some_dev_dart_plugin.dart';"));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates Dart plugin registrant', () async {
    final command = _DummyFlutterCommand();
    final CommandRunner<void> runner = createTestCommandRunner(command);

    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dart_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    await runner.run(<String>['dummy']);

    final File generatedMain = fileSystem.file('tizen/flutter/generated_main.dart');
    expect(generatedMain, exists);
    expect(generatedMain.readAsStringSync(), contains('''
import 'package:some_dart_plugin/some_dart_plugin.dart';
import 'package:flutter/src/dart_plugin_registrant.dart';

@pragma('vm:entry-point')
class _PluginRegistrant {
  @pragma('vm:entry-point')
  static void register() {
    SomeDartPlugin.register();
  }
}
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates Dart plugin registrant with dartFileName', () async {
    final command = _DummyFlutterCommand();
    final CommandRunner<void> runner = createTestCommandRunner(command);

    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dart_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    fileSystem.file('some_dart_plugin/pubspec.yaml').writeAsStringSync('''
name: some_dart_plugin
flutter:
  plugin:
    platforms:
      tizen:
        dartPluginClass: SomeDartPlugin
        dartFileName: src/some_dart_plugin_tizen.dart
''');
    await runner.run(<String>['dummy']);

    final File generatedMain = fileSystem.file('tizen/flutter/generated_main.dart');
    expect(generatedMain, exists);
    expect(
      generatedMain.readAsStringSync(),
      contains("import 'package:some_dart_plugin/src/some_dart_plugin_tizen.dart';"),
    );
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Forwards the isolate spawn message to the entrypoint', () async {
    final command = _DummyFlutterCommand();
    final CommandRunner<void> runner = createTestCommandRunner(command);

    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dart_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    await runner.run(<String>['dummy']);

    // Isolate.spawnUri(Platform.script, args, message) delivers `message` only
    // to an entrypoint that declares a second parameter. A normal launch passes
    // `args` alone, so the app's own default for the second parameter applies.
    final File generatedMain = fileSystem.file('tizen/flutter/generated_main.dart');
    expect(generatedMain, exists);
    expect(generatedMain.readAsStringSync(), contains('''
const Object _noMessage = Object();

@pragma('vm:entry-point')
void main(List<String> args, [Object? message = _noMessage]) {
  if (!identical(message, _noMessage) && entrypoint.main is _BinaryFunction) {
    (entrypoint.main as dynamic)(args, message);
  } else if (entrypoint.main is _UnaryFunction) {
    (entrypoint.main as _UnaryFunction)(args);
  } else {
    (entrypoint.main as _NullaryFunction)();
  }
}
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  // `flutter` is written outside [writePubspecs], which would put its pubspec
  // at the root and overwrite the app's.
  void addFlutterDependency(List<Package> graph, String packageName) {
    writePackageGraph(<Package>[
      for (final Package package in graph)
        (
          name: package.name,
          pluginType: package.pluginType,
          dependencies: <String>[
            ...package.dependencies,
            if (package.name == packageName) 'flutter',
          ],
          devDependencies: package.devDependencies,
        ),
      (
        name: 'flutter',
        pluginType: PluginType.none,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    fileSystem.file('flutter_sdk/pubspec.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync('name: flutter\n');
    final File packageConfigFile = fileSystem.file('.dart_tool/package_config.json');
    final packageConfig = jsonDecode(packageConfigFile.readAsStringSync()) as Map<String, Object?>;
    (packageConfig['packages']! as List<Object?>).add(<String, Object?>{
      'name': 'flutter',
      'rootUri': '../flutter_sdk',
      'packageUri': 'lib/',
      'languageVersion': '3.7',
    });
    packageConfigFile.writeAsStringSync(jsonEncode(packageConfig));
  }

  testUsingContext('Skips Tizen tooling for packages that do not depend on Flutter', () async {
    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    final graph = <Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_native_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_native_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ];
    await validatesComputeTransitiveDependencies(graph);

    await ensureReadyForTizenTooling(FlutterProject.fromDirectoryTest(fileSystem.currentDirectory));
    expect(fileSystem.file('tizen/flutter/generated_plugin_registrant.h'), isNot(exists));

    // A transitive dependency on Flutter is enough.
    addFlutterDependency(graph, 'some_native_plugin');

    await ensureReadyForTizenTooling(FlutterProject.fromDirectoryTest(fileSystem.currentDirectory));
    expect(fileSystem.file('tizen/flutter/generated_plugin_registrant.h'), exists);
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  });

  testUsingContext('Generates native plugin registrant for C++', () async {
    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_native_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_native_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    final File cppPluginRegistrant = fileSystem.file('tizen/flutter/generated_plugin_registrant.h');
    expect(cppPluginRegistrant, exists);
    expect(cppPluginRegistrant.readAsStringSync(), contains('''
#include "some_native_plugin.h"

// Registers Flutter plugins.
void RegisterPlugins(flutter::PluginRegistry *registry) {
  SomeNativePluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("SomeNativePlugin"));
}
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Keeps generated files out of the tizen directory for native apps', () async {
    final command = _DummyFlutterCommand();
    final CommandRunner<void> runner = createTestCommandRunner(command);

    fileSystem.file('tizen/tizen-manifest.xml')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
<manifest package="package_id" version="1.0.0" api-version="6.0">
    <ui-application appid="app_id" exec="runner" type="flutter"/>
</manifest>
''');

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dart_plugin', 'some_native_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dart_plugin',
        pluginType: PluginType.dart,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
      (
        name: 'some_native_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    await runner.run(<String>['dummy']);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    expect(
      fileSystem.directory('tizen').listSync(recursive: true).map((FileSystemEntity e) => e.path),
      equals(<String>['tizen/tizen-manifest.xml']),
    );
    expect(fileSystem.file('.dart_tool/tizen/generated_main.dart'), exists);
    expect(fileSystem.file('.dart_tool/tizen/.app.deps.json'), exists);
    // The C++ plugin registrant is generated only when building plugins.
    expect(fileSystem.file('.dart_tool/tizen/generated_plugin_registrant.h'), isNot(exists));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates native plugin registrant for C#', () async {
    fileSystem.file('tizen/Runner.csproj').createSync(recursive: true);
    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    final Directory pluginDir = fileSystem.directory('/some_native_plugin');
    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_native_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_native_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    pluginDir.childFile('tizen/project_def.prop')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
APPNAME = some_native_plugin
type = staticLib
''');
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    final File csharpPluginRegistrant =
        fileSystem.file('tizen/flutter/GeneratedPluginRegistrant.cs');
    expect(csharpPluginRegistrant, exists);
    expect(csharpPluginRegistrant.readAsStringSync(), contains('''
internal class GeneratedPluginRegistrant
{
    [DllImport("flutter_plugins.so")]
    public static extern void SomeNativePluginRegisterWithRegistrar(
        FlutterDesktopPluginRegistrar registrar);

    public static void RegisterPlugins(IPluginRegistry registry)
    {
        SomeNativePluginRegisterWithRegistrar(
            registry.GetRegistrarForPlugin("SomeNativePlugin"));
    }
}
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Fails if a native app depends on a C# plugin', () async {
    fileSystem.file('tizen/Runner.csproj').createSync(recursive: true);
    fileSystem.file('tizen/tizen-manifest.xml')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
<manifest package="package_id" version="1.0.0" api-version="6.0">
    <ui-application appid="app_id" exec="Runner.dll" type="flutter"/>
</manifest>
''');

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dotnet_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dotnet_plugin',
        pluginType: PluginType.dotnet,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);

    await expectLater(
      () => injectTizenPlugins(project),
      throwsToolExit(message: 'cannot use C# plugins: some_dotnet_plugin'),
    );
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates .NET plugin registrant for C#', () async {
    fileSystem.file('tizen/Runner.csproj').createSync(recursive: true);
    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    final Directory pluginDir = fileSystem.directory('/some_dotnet_plugin');
    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dotnet_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dotnet_plugin',
        pluginType: PluginType.dotnet,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    final File csharpPluginRegistrant =
        fileSystem.file('tizen/flutter/GeneratedPluginRegistrant.cs');
    expect(csharpPluginRegistrant, exists);
    expect(csharpPluginRegistrant.readAsStringSync(), contains('''
internal class GeneratedPluginRegistrant
{
    public static void RegisterPlugins(IPluginRegistry registry)
    {
        DotnetPluginRegistry.Instance.AddPlugin(
            new global::SomeDotnetPlugin.SomeDotnetPlugin());
    }
}
'''));

    final File dotnetIntermediateTarget =
        fileSystem.file('tizen/obj/Runner.csproj.flutter.targets');
    expect(dotnetIntermediateTarget, exists);
    expect(dotnetIntermediateTarget.readAsStringSync(), contains('''
<?xml version="1.0" encoding="utf-8" standalone="no"?>
<Project ToolsVersion="14.0" xmlns="http://schemas.microsoft.com/developer/msbuild/2003">
  <ItemGroup>
    <ProjectReference Include="${pluginDir.path}/tizen/SomeDotnetPlugin.csproj" />
  </ItemGroup>
</Project>
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates .NET plugin registrants for C# multi', () async {
    fileSystem.file('tizen/ui/Runner.csproj').createSync(recursive: true);
    fileSystem.file('tizen/ui/tizen-manifest.xml').createSync(recursive: true);
    fileSystem.file('tizen/service/RunnerService.csproj').createSync(recursive: true);
    fileSystem.file('tizen/service/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_dotnet_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_dotnet_plugin',
        pluginType: PluginType.dotnet,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    final intermediateFiles = <File>[
      fileSystem.file('tizen/ui/flutter/GeneratedPluginRegistrant.cs'),
      fileSystem.file('tizen/ui/obj/Runner.csproj.flutter.targets'),
      fileSystem.file('tizen/service/flutter/GeneratedPluginRegistrant.cs'),
      fileSystem.file('tizen/service/obj/RunnerService.csproj.flutter.targets'),
    ];
    for (final file in intermediateFiles) {
      expect(file, exists);
    }
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates plugins & extra info file for C++', () async {
    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_native_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_native_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    final File appDepsJson = fileSystem.file('tizen/.app.deps.json');
    expect(appDepsJson, exists);
    expect(appDepsJson.readAsStringSync(), contains('''
  "info": "This is a generated file; do not edit or check into version control.",
  "plugins": [
    {
      "name": "some_native_plugin",
      "version": ""
    }
  ],
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Generates plugins & extra info file for C#', () async {
    fileSystem.file('tizen/Runner.csproj').createSync(recursive: true);
    fileSystem.file('tizen/tizen-manifest.xml').createSync(recursive: true);

    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['some_native_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'some_native_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    fileSystem.directory('/some_native_plugin').childFile('tizen/project_def.prop')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
APPNAME = some_native_plugin
type = staticLib
''');
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);
    await injectTizenPlugins(project);

    final File appDepsJson = fileSystem.file('tizen/.app.deps.json');
    expect(appDepsJson, exists);
    expect(appDepsJson.readAsStringSync(), contains('''
  "info": "This is a generated file; do not edit or check into version control.",
  "plugins": [
    {
      "name": "some_native_plugin",
      "version": ""
    }
  ],
'''));
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Skips plugins whose pubspec.yaml is not valid UTF-8', () async {
    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['good_plugin', 'bad_plugin'],
        devDependencies: <String>[],
      ),
      (
        name: 'good_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
      (
        name: 'bad_plugin',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
    ]);
    fileSystem.file('/bad_plugin/pubspec.yaml').writeAsBytesSync(<int>[0xff, 0xfe, 0xfd]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);

    final List<TizenPlugin> plugins = await findTizenPlugins(project);
    expect(plugins.map((TizenPlugin p) => p.name), <String>['good_plugin']);
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  testUsingContext('Lists plugins in dependency order', () async {
    await validatesComputeTransitiveDependencies(<Package>[
      (
        name: 'my_app',
        pluginType: PluginType.none,
        dependencies: <String>['plugin_a', 'plugin_z'],
        devDependencies: <String>[],
      ),
      (
        name: 'plugin_a',
        pluginType: PluginType.native,
        dependencies: <String>[],
        devDependencies: <String>[],
      ),
      (
        name: 'plugin_z',
        pluginType: PluginType.native,
        dependencies: <String>['plugin_a'],
        devDependencies: <String>[],
      ),
    ]);
    project = FlutterProject.fromDirectoryTest(fileSystem.currentDirectory);

    final List<TizenPlugin> plugins = await findTizenPlugins(project);
    expect(plugins.map((TizenPlugin p) => p.name), <String>['plugin_a', 'plugin_z']);
  }, overrides: <Type, Generator>{
    FileSystem: () => fileSystem,
    ProcessManager: () => FakeProcessManager.any(),
  }, testOn: 'posix');

  TizenPlugin pluginFromYaml(String yaml) => TizenPlugin.fromYaml(
        'some_plugin',
        fileSystem.directory('/some_plugin/tizen'),
        loadYaml(yaml) as YamlMap,
        isDevDependency: false,
      );

  testWithoutContext('Accepts valid plugin specifications', () {
    expect(pluginFromYaml('pluginClass: SomePlugin\nfileName: some_plugin.h').isDotnet(), isFalse);
    expect(
      pluginFromYaml('namespace: Some.Plugin\npluginClass: SomePlugin\nfileName: Some.csproj')
          .isDotnet(),
      isTrue,
    );
    expect(pluginFromYaml('dartPluginClass: SomePlugin').hasDart(), isTrue);
    expect(
      pluginFromYaml('dartPluginClass: SomePlugin\ndartFileName: src/some_plugin.dart')
          .dartFileName,
      'src/some_plugin.dart',
    );
    expect(pluginFromYaml('ffiPlugin: true').hasMethodChannel(), isFalse);
    expect(pluginFromYaml('default_package: some_plugin_tizen').hasDart(), isFalse);
  });

  testWithoutContext('Rejects invalid plugin specifications', () {
    const invalid = <String, String>{
      'fileName: some_plugin.h': 'is missing `pluginClass` or `dartPluginClass`',
      'pluginClass: "SomePlugin(); evil(); //"': 'has an invalid `pluginClass`',
      'dartPluginClass: "Evil(); class Evil"': 'has an invalid `dartPluginClass`',
      'namespace: "Some; using Evil"\npluginClass: SomePlugin': 'has an invalid `namespace`',
      'pluginClass: SomePlugin\nfileName: "some_plugin.h\\"\\n#include \\"/etc/passwd"':
          'has an invalid `fileName`',
      'pluginClass: SomePlugin\nfileName: ../../evil.h': 'has an invalid `fileName`',
      'dartFileName: src/some_plugin.dart\nffiPlugin: true':
          'specifies `dartFileName` without `dartPluginClass`',
      'dartPluginClass: SomePlugin\ndartFileName: "a.dart\';import \'evil.dart"':
          'has an invalid `dartFileName`',
      'dartPluginClass: SomePlugin\ndartFileName: src/../../evil.dart':
          'has an invalid `dartFileName`',
      'dartPluginClass: SomePlugin\ndartFileName: 123': 'has an invalid `dartFileName`',
      'pluginClass: 123\ndartPluginClass: SomePlugin': 'has an invalid `pluginClass`',
      'pluginClass: SomePlugin\ndartPluginClass: 123': 'has an invalid `dartPluginClass`',
      'ffiPlugin: true\ndartPluginClass: 123': 'has an invalid `dartPluginClass`',
      'default_package: some_plugin_tizen\ndartPluginClass: 123':
          'has an invalid `dartPluginClass`',
      'namespace: [Some]\npluginClass: SomePlugin': 'has an invalid `namespace`',
      'pluginClass: SomePlugin\nfileName: 123': 'has an invalid `fileName`',
    };
    for (final MapEntry<String, String> entry in invalid.entries) {
      expect(
        () => pluginFromYaml(entry.key),
        throwsToolExit(message: 'The plugin `some_plugin` ${entry.value}'),
        reason: entry.key,
      );
    }
  });
}

class _DummyFlutterCommand extends FlutterCommand with DartPluginRegistry {
  _DummyFlutterCommand({this.buildMode = BuildMode.debug}) {
    usesTargetOption();
  }

  final BuildMode buildMode;

  @override
  String name = 'dummy';

  @override
  String description = '';

  @override
  BuildMode getBuildMode() {
    return buildMode;
  }

  @override
  Future<FlutterCommandResult> runCommand() async {
    return const FlutterCommandResult(ExitStatus.success);
  }
}
