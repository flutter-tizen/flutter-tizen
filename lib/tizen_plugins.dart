// Copyright 2020 Samsung Electronics Co., Ltd. All rights reserved.
// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:collection';
import 'dart:convert';

import 'package:analyzer/dart/analysis/analysis_context.dart';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:file/file.dart';
import 'package:flutter_tools/src/artifacts.dart';
import 'package:flutter_tools/src/base/common.dart';
import 'package:flutter_tools/src/base/file_system.dart';
import 'package:flutter_tools/src/build_info.dart';
import 'package:flutter_tools/src/build_system/targets/web.dart';
import 'package:flutter_tools/src/cache.dart';
import 'package:flutter_tools/src/compile.dart';
import 'package:flutter_tools/src/dart/language_version.dart';
import 'package:flutter_tools/src/dart/package_map.dart';
import 'package:flutter_tools/src/dart/pub.dart';
import 'package:flutter_tools/src/flutter_plugins.dart';
import 'package:flutter_tools/src/globals.dart' as globals;
import 'package:flutter_tools/src/package_graph.dart';
import 'package:flutter_tools/src/platform_plugins.dart';
import 'package:flutter_tools/src/plugins.dart';
import 'package:flutter_tools/src/project.dart';
import 'package:flutter_tools/src/runner/flutter_command.dart';
import 'package:package_config/package_config.dart';
import 'package:yaml/yaml.dart';

import 'tizen_cache.dart';
import 'tizen_project.dart';
import 'tizen_sdk.dart';

/// Constant for 'namespace' key in plugin maps.
const kNamespace = 'namespace';

/// Constant for 'fileName' key in plugin maps.
const kFileName = 'fileName';

/// Constant for 'filePath' key in plugin maps.
const kFilePath = 'filePath';

/// Constant for 'libName' key in plugin maps.
const kLibName = 'libName';

final RegExp _identifierPattern = RegExp(
  r'^[a-zA-Z_$][a-zA-Z0-9_$]*(\.[a-zA-Z_$][a-zA-Z0-9_$]*)*$',
);
final RegExp _fileNamePattern = RegExp(r'^\w[\w.-]*$');

/// Contains the parameters to template a Tizen plugin.
///
/// The [name] of the plugin is required. Either [dartPluginClass] or
/// [pluginClass] are required. [pluginClass] will be the entry point to the
/// plugin's native code. If [pluginClass] is not empty, the [fileName]
/// containing the plugin's code is required. If the plugin is written in C#,
/// the [namespace] is required and the [fileName] should be the name of
/// the project file (e.g. "MyPlugin.csproj").
///
/// Source: [LinuxPlugin] in `platform_plugins.dart`
class TizenPlugin extends PluginPlatform implements NativeOrDartPlugin {
  TizenPlugin({
    required this.name,
    required this.directory,
    this.namespace,
    this.pluginClass,
    this.dartPluginClass,
    this.dartFileName,
    this.fileName,
    required this.isDevDependency,
  });

  /// See: [WebPlugin.fromYaml] in `platform_plugins.dart`
  static TizenPlugin fromYaml(
    String name,
    Directory directory,
    YamlMap yaml, {
    required bool isDevDependency,
  }) {
    final Object? pluginClass = yaml[kPluginClass];
    final Object? dartPluginClass = yaml[kDartPluginClass];
    final Object? dartFileName = yaml[kDartFileName];
    final Object? namespace = yaml[kNamespace];
    final Object? fileName = yaml[kFileName];
    if (pluginClass is! String &&
        dartPluginClass is! String &&
        yaml[kFfiPlugin] != true &&
        yaml[kDefaultPackage] is! String) {
      throwToolExit(
        'The plugin `$name` is missing `pluginClass` or `dartPluginClass` '
        'in its tizen plugin declaration.',
      );
    }
    for (final MapEntry<String, Object?> entry in <String, Object?>{
      kPluginClass: pluginClass,
      kDartPluginClass: dartPluginClass,
      kNamespace: namespace,
    }.entries) {
      final Object? value = entry.value;
      if (value != null && (value is! String || !_identifierPattern.hasMatch(value))) {
        throwToolExit(
          'The plugin `$name` has an invalid `${entry.key}` in its tizen plugin declaration.',
        );
      }
    }
    if (fileName != null && (fileName is! String || !_fileNamePattern.hasMatch(fileName))) {
      throwToolExit(
          'The plugin `$name` has an invalid `fileName` in its tizen plugin declaration.');
    }
    if (dartFileName != null && dartPluginClass is! String) {
      throwToolExit('The plugin `$name` specifies `dartFileName` without `dartPluginClass` '
          'in its tizen plugin declaration.');
    }
    if (dartFileName != null &&
        (dartFileName is! String || !isValidPluginDartFileName(dartFileName))) {
      throwToolExit(
          'The plugin `$name` has an invalid `dartFileName` in its tizen plugin declaration.');
    }
    return TizenPlugin(
      name: name,
      directory: directory,
      namespace: namespace as String?,
      pluginClass: pluginClass as String?,
      dartPluginClass: dartPluginClass as String?,
      dartFileName: dartFileName as String?,
      fileName: fileName as String?,
      isDevDependency: isDevDependency,
    );
  }

  static const kConfigKey = 'tizen';

  final String name;
  final Directory directory;
  final String? namespace;
  final String? pluginClass;
  final String? dartPluginClass;
  final String? dartFileName;
  final String? fileName;
  final bool isDevDependency;

  @override
  bool hasMethodChannel() => pluginClass != null;

  @override
  bool hasFfi() => hasDart();

  @override
  bool hasDart() => dartPluginClass != null;

  bool isDotnet() => fileName?.endsWith('.csproj') ?? false;

  @override
  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'name': name,
      'isDevDependency': isDevDependency,
      if (namespace != null) kNamespace: namespace,
      if (pluginClass != null) kPluginClass: pluginClass,
      if (dartPluginClass != null) kDartPluginClass: dartPluginClass,
      if (dartPluginClass != null) kDartFileName: dartFileName ?? '$name.dart',
      if (fileName != null) kFileName: fileName,
      if (fileName != null) kFilePath: directory.childFile(fileName!).path,
      if (libName != null) kLibName: isSharedLib ? libName : 'flutter_plugins',
    };
  }

  File get projectFile => directory.childFile('project_def.prop');

  late final Map<String, String> _projectProperties = () {
    return parseIniFile(projectFile);
  }();

  bool get isSharedLib => _projectProperties['type'] == 'sharedLib';

  String? get libName => _projectProperties['APPNAME']?.toLowerCase();
}

/// Any [FlutterCommand] that references [targetFile] should extend this mixin
/// to ensure that `generated_main.dart` is created and updated properly.
///
/// See: [FlutterCommand.verifyThenRunCommand] in `flutter_command.dart`
mixin DartPluginRegistry on FlutterCommand {
  String? _targetFile;

  bool get _usesTargetOption => argParser.options.containsKey('target');

  @override
  Future<FlutterCommandResult> verifyThenRunCommand(String? commandPath) async {
    final FlutterProject project = FlutterProject.current();
    final tizenProject = TizenProject.fromFlutter(project);
    if (_usesTargetOption && tizenProject.existsSync() && !project.isPlugin) {
      if (shouldRunPub) {
        await pub.get(
          context: PubContext.getVerifyContext(name),
          project: project,
          checkUpToDate: cachePubGet,
        );
      }

      final File mainDart = globals.fs.file(super.targetFile);
      final File generatedMainDart = tizenProject.managedDirectory.childFile('generated_main.dart');
      await generateEntrypointWithPluginRegistrant(project, mainDart, generatedMainDart);
      _targetFile = generatedMainDart.path;
    }
    return super.verifyThenRunCommand(commandPath);
  }

  @override
  String get targetFile => _targetFile ?? super.targetFile;

  /// The entrypoint given by the user (relative to the current directory, or
  /// absolute), which [targetFile] wraps.
  String get userTargetFile => super.targetFile;

  /// See: [KernelCompiler.compile] in `compile.dart`
  @override
  Future<BuildInfo> getBuildInfo({
    BuildMode? forcedBuildMode,
    File? forcedTargetFile,
    bool? forcedUseLocalCanvasKit,
    bool? forcedWebEnableHotReload,
  }) async {
    final BuildInfo buildInfo = await super.getBuildInfo(
      forcedBuildMode: forcedBuildMode,
      forcedTargetFile: forcedTargetFile,
      forcedUseLocalCanvasKit: forcedUseLocalCanvasKit,
      forcedWebEnableHotReload: forcedWebEnableHotReload,
    );

    // The generated main contains the Dart plugin registrant.
    final File dartPluginRegistrant = globals.fs.file(targetFile);
    final PackageConfig packageConfig = await loadPackageConfigWithLogging(
      findPackageConfigFileOrDefault(FlutterProject.current().directory),
      logger: globals.logger,
    );
    String? dartPluginRegistrantUri;
    if (dartPluginRegistrant.existsSync()) {
      final Uri dartPluginRegistrantFileUri = dartPluginRegistrant.uri;
      dartPluginRegistrantUri =
          packageConfig.toPackageUriForWorkspace(dartPluginRegistrantFileUri)?.toString() ??
              dartPluginRegistrantFileUri.toString();
    }
    // See the engine's FindAndInvokeDartPluginRegistrant().
    buildInfo.dartDefines.add('flutter.dart_plugin_registrant=$dartPluginRegistrantUri');

    return buildInfo;
  }
}

/// Finds entry point functions annotated with `@pragma('vm:entry-point')`
/// from [dartFile] and returns their names.
List<String> _findDartEntrypoints(File dartFile) {
  final String path = dartFile.absolute.path;
  final String dartSdkPath = globals.artifacts!.getArtifactPath(Artifact.engineDartSdkPath);
  final collection = AnalysisContextCollection(
    includedPaths: <String>[path],
    sdkPath: dartSdkPath,
  );
  final AnalysisContext context = collection.contextFor(path);
  final SomeParsedUnitResult parsed = context.currentSession.getParsedUnit(path);
  final names = <String>['main'];
  if (parsed is ParsedUnitResult) {
    for (final FunctionDeclaration function
        in parsed.unit.declarations.whereType<FunctionDeclaration>()) {
      if (function.name.lexeme == 'main') {
        continue;
      }
      for (final Annotation annotation in function.metadata) {
        if (annotation.name.name != 'pragma') {
          continue;
        }
        final ArgumentList? arguments = annotation.arguments;
        if (arguments != null &&
            arguments.arguments.isNotEmpty &&
            arguments.arguments.first.toSource().contains('vm:entry-point')) {
          names.add(function.name.lexeme);
        }
      }
    }
  }
  return names;
}

const _generatedMainTemplate = '''
//
// Generated file. Do not edit.
//
// @dart = {{dartLanguageVersion}}

// ignore_for_file: avoid_classes_with_only_static_members
// ignore_for_file: avoid_dynamic_calls
// ignore_for_file: avoid_private_typedef_functions
// ignore_for_file: depend_on_referenced_packages
// ignore_for_file: directives_ordering
// ignore_for_file: lines_longer_than_80_chars
// ignore_for_file: unnecessary_cast
// ignore_for_file: unused_import

import '{{mainImport}}' as entrypoint;
{{#plugins}}
import 'package:{{name}}/{{dartFileName}}';
{{/plugins}}
import 'package:flutter/src/dart_plugin_registrant.dart';

@pragma('vm:entry-point')
class _PluginRegistrant {
  @pragma('vm:entry-point')
  static void register() {
{{#plugins}}
    {{dartPluginClass}}.register();
{{/plugins}}
  }
}

typedef _BinaryFunction = dynamic Function(List<String> args, Never message);
typedef _UnaryFunction = dynamic Function(List<String> args);
typedef _NullaryFunction = dynamic Function();

const Object _noMessage = Object();

{{#dartEntrypoints}}
@pragma('vm:entry-point')
void {{name}}(List<String> args, [Object? message = _noMessage]) {
  if (!identical(message, _noMessage) && entrypoint.{{name}} is _BinaryFunction) {
    (entrypoint.{{name}} as dynamic)(args, message);
  } else if (entrypoint.{{name}} is _UnaryFunction) {
    (entrypoint.{{name}} as _UnaryFunction)(args);
  } else {
    (entrypoint.{{name}} as _NullaryFunction)();
  }
}
{{/dartEntrypoints}}
''';

/// See:
/// - [WebEntrypointTarget.build] in `web.dart`
/// - [generateMainDartWithPluginRegistrant] in `flutter_plugins.dart`
Future<void> generateEntrypointWithPluginRegistrant(
  FlutterProject project,
  File mainFile,
  File newMainFile,
) async {
  // To avoid any conflict, ensure that a registrant file generated by
  // DartPluginRegistrantTarget is not present when building a Tizen app.
  // Issue: https://github.com/flutter-tizen/plugins/issues/341
  if (project.dartPluginRegistrant.existsSync()) {
    project.dartPluginRegistrant.deleteSync();
  }

  final PackageConfig packageConfig = await loadPackageConfigWithLogging(
    findPackageConfigFileOrDefault(project.directory),
    logger: globals.logger,
  );
  final Uri mainFileUri = mainFile.absolute.uri;
  final LanguageVersion languageVersion = determineLanguageVersion(
    mainFile,
    packageConfig.packageOf(mainFileUri),
    Cache.flutterRoot!,
  );
  final Uri mainUri = packageConfig.toPackageUriForWorkspace(mainFileUri) ?? mainFileUri;
  final List<String> dartEntrypoints = _findDartEntrypoints(mainFile);
  List<TizenPlugin> dartPlugins = await findTizenPlugins(project, dartOnly: true);
  if (FlutterCommand.current?.getBuildMode().isRelease ?? false) {
    dartPlugins = dartPlugins.where((p) => !p.isDevDependency).toList();
  }

  final context = <String, Object>{
    'mainImport': mainUri.toString(),
    'dartLanguageVersion': languageVersion.toString(),
    'dartEntrypoints': dartEntrypoints.map((String name) => <String, String>{'name': name}),
    'plugins': dartPlugins.map((TizenPlugin plugin) => plugin.toMap()),
  };
  await renderTemplateToFile(
    _generatedMainTemplate,
    context,
    newMainFile,
  );
}

/// https://github.com/flutter-tizen/plugins
const _kKnownPlugins = <String, List<String>>{
  'audioplayers': <String>[],
  'battery_plus': <String>[],
  'camera': <String>[],
  'connectivity_plus': <String>[],
  'device_info_plus': <String>[],
  'flutter_app_badger': <String>[],
  'flutter_secure_storage': <String>[],
  'flutter_tts': <String>[],
  'flutter_webrtc': <String>[],
  'geolocator': <String>[],
  'google_maps_flutter': <String>[],
  'google_sign_in': <String>[],
  'image_picker': <String>[],
  'in_app_purchase': <String>[],
  'integration_test': <String>[],
  'network_info_plus': <String>[],
  'package_info_plus': <String>[],
  'path_provider': <String>[],
  'permission_handler': <String>[],
  'sensors_plus': <String>[],
  'shared_preferences': <String>[],
  'sqflite': <String>[],
  'url_launcher': <String>[],
  'video_player': <String>[],
  'wakelock_plus': <String>[],
  'webview_flutter': <String>['webview_flutter_tizen', 'webview_flutter_lwe'],
};

/// This function is expected to be called whenever
/// [FlutterProject.ensureReadyForPlatformSpecificTooling] is called.
///
/// See: [FlutterProject.ensureReadyForPlatformSpecificTooling] in `project.dart`
Future<void> ensureReadyForTizenTooling(FlutterProject project) async {
  if (!project.directory.existsSync() || project.isPlugin) {
    return;
  }
  // See https://github.com/flutter/flutter/issues/189550.
  if (!_dependsOnFlutter(PackageGraph.load(project), project.manifest.appName)) {
    return;
  }
  final tizenProject = TizenProject.fromFlutter(project);
  await tizenProject.ensureReadyForPlatformSpecificTooling();

  await _ensurePluginsReadyForTizenTooling(project);
  await injectTizenPlugins(project);
  await _informAvailableTizenPlugins(project);
}

/// Whether [packageName] depends on the `flutter` package, directly or
/// transitively, according to the resolved package [graph].
///
/// Source: `PackagesGetCommand._dependsOnFlutter` in `packages.dart`
bool _dependsOnFlutter(PackageGraph graph, String packageName) {
  final visited = <String>{};
  final toVisit = Queue<String>.of(<String>[packageName]);
  while (toVisit.isNotEmpty) {
    final String current = toVisit.removeFirst();
    if (!visited.add(current)) {
      continue;
    }
    if (current == 'flutter') {
      return true;
    }
    final List<String>? dependencies = graph.dependencies[current];
    if (dependencies != null) {
      toVisit.addAll(dependencies);
    }
  }
  return false;
}

Future<void> _ensurePluginsReadyForTizenTooling(FlutterProject project) async {
  final List<TizenPlugin> dotnetPlugins = await findTizenPlugins(project, dotnetOnly: true);
  for (final plugin in dotnetPlugins) {
    final File? projectFile = findDotnetProjectFile(plugin.directory);
    if (projectFile != null) {
      updateDotnetUserProjectFile(projectFile);
    }
  }
}

/// See: [injectPlugins] in `flutter_plugins.dart`
Future<void> injectTizenPlugins(FlutterProject project) async {
  final tizenProject = TizenProject.fromFlutter(project);
  if (tizenProject.existsSync()) {
    List<TizenPlugin> cppPlugins = await findTizenPlugins(project, cppOnly: true);
    List<TizenPlugin> dotnetPlugins = await findTizenPlugins(project, dotnetOnly: true);
    if (FlutterCommand.current?.getBuildMode().isRelease ?? false) {
      cppPlugins = cppPlugins.where((TizenPlugin p) => !p.isDevDependency).toList();
      dotnetPlugins = dotnetPlugins.where((TizenPlugin p) => !p.isDevDependency).toList();
    }
    if (tizenProject.usesPrebuiltRunner && dotnetPlugins.isNotEmpty) {
      throwToolExit(
        'Native apps (type="flutter") cannot use C# plugins: '
        '${dotnetPlugins.map((TizenPlugin plugin) => plugin.name).join(', ')}',
      );
    }
    await _writeAppDepndencyInfo(project);
    await _writeTizenPluginRegistrant(tizenProject, cppPlugins, dotnetPlugins);
    if (tizenProject.isDotnet) {
      await _writeIntermediateDotnetFiles(tizenProject, dotnetPlugins);
    }
  }
}

Future<void> _informAvailableTizenPlugins(FlutterProject project) async {
  final List<String> plugins =
      (await findPlugins(project, logger: globals.logger)).map((Plugin p) => p.name).toList();
  for (final plugin in plugins) {
    final tizenPlugin = '${plugin}_tizen';
    if (_kKnownPlugins.containsKey(plugin) &&
        !plugins.contains(tizenPlugin) &&
        !_kKnownPlugins[plugin]!
            .any((String recommendedPlugin) => plugins.contains(recommendedPlugin))) {
      final List<String> recommendedPlugins = _kKnownPlugins[plugin]!;
      if (recommendedPlugins.isEmpty) {
        globals.printWarning(
            '$tizenPlugin is available on pub.dev. Did you forget to add to pubspec.yaml?');
      } else {
        globals.printWarning(
            '[${recommendedPlugins.sublist(0, recommendedPlugins.length - 1).join(', ')} or ${recommendedPlugins.last}] is available on pub.dev. Did you forget to add to pubspec.yaml?');
      }
    }
  }
}

/// Returns the `pubspec.yaml` files of all packages that [project] depends on,
/// which declare whether the packages are Tizen plugins.
Future<List<File>> findDependencyPubspecs(FlutterProject project) async {
  final PackageConfig packageConfig = await loadPackageConfigWithLogging(
    findPackageConfigFileOrDefault(project.directory),
    logger: globals.logger,
  );
  return <File>[
    for (final Dependency dependency in computeTransitiveDependencies(project, packageConfig))
      project.directory.fileSystem.file(dependency.rootUri.resolve('pubspec.yaml')),
  ];
}

/// Source: [findPlugins] in `flutter_plugins.dart`
Future<List<TizenPlugin>> findTizenPlugins(
  FlutterProject project, {
  bool dartOnly = false,
  bool cppOnly = false,
  bool dotnetOnly = false,
  bool throwOnError = true,
}) async {
  final plugins = <TizenPlugin>[];
  final FileSystem fs = project.directory.fileSystem;
  for (final Plugin upstreamPlugin
      in await findPlugins(project, logger: globals.logger, throwOnError: throwOnError)) {
    final TizenPlugin? plugin = await _pluginFromPackage(
      upstreamPlugin.name,
      fs.directory(upstreamPlugin.path).uri,
      isDevDependency: upstreamPlugin.isDevDependency,
      fileSystem: fs,
    );
    if (plugin == null) {
      continue;
    } else if (dartOnly && !plugin.hasDart()) {
      continue;
    } else if (cppOnly && (!plugin.hasMethodChannel() || plugin.isDotnet())) {
      continue;
    } else if (dotnetOnly && (!plugin.hasMethodChannel() || !plugin.isDotnet())) {
      continue;
    }
    plugins.add(plugin);
  }
  return plugins;
}

/// Source: [_pluginFromPackage] in `flutter_plugins.dart`
Future<TizenPlugin?> _pluginFromPackage(
  String name,
  Uri packageRoot, {
  required bool isDevDependency,
  FileSystem? fileSystem,
}) async {
  final FileSystem fs = fileSystem ?? globals.fs;
  final File pubspecFile = fs.file(packageRoot.resolve('pubspec.yaml'));
  if (!pubspecFile.existsSync()) {
    return null;
  }

  Object? pubspec;
  try {
    pubspec = loadYaml(await pubspecFile.readAsString());
  } on YamlException catch (err) {
    globals.printTrace('Failed to parse plugin manifest for $name: $err');
  } on FileSystemException catch (err) {
    globals.printTrace('Failed to read plugin manifest for $name: $err');
  }
  if (pubspec == null || pubspec is! YamlMap) {
    return null;
  }
  final Object? flutterConfig = pubspec['flutter'];
  if (flutterConfig == null || flutterConfig is! YamlMap || !flutterConfig.containsKey('plugin')) {
    return null;
  }

  final Directory packageDir = fs.directory(packageRoot);
  globals.printTrace('Found plugin $name at ${packageDir.path}');

  final pluginYaml = flutterConfig['plugin'] as YamlMap?;
  if (pluginYaml == null || pluginYaml['platforms'] == null) {
    return null;
  }
  final platformsYaml = pluginYaml['platforms'] as YamlMap?;
  if (platformsYaml == null || platformsYaml[TizenPlugin.kConfigKey] == null) {
    return null;
  }
  return TizenPlugin.fromYaml(
    name,
    packageDir.childDirectory('tizen'),
    platformsYaml[TizenPlugin.kConfigKey]! as YamlMap,
    isDevDependency: isDevDependency,
  );
}

const _cppPluginRegistryTemplate = '''
//
// Generated file. Do not edit.
//

// clang-format off

#ifndef GENERATED_PLUGIN_REGISTRANT_
#define GENERATED_PLUGIN_REGISTRANT_

#include <flutter/plugin_registry.h>

{{#cppPlugins}}
#include "{{fileName}}"
{{/cppPlugins}}

// Registers Flutter plugins.
void RegisterPlugins(flutter::PluginRegistry *registry) {
{{#cppPlugins}}
  {{pluginClass}}RegisterWithRegistrar(
      registry->GetRegistrarForPlugin("{{pluginClass}}"));
{{/cppPlugins}}
}

#endif  // GENERATED_PLUGIN_REGISTRANT_
''';

const _csharpPluginRegistryTemplate = '''
//
// Generated file. Do not edit.
//

using System;
using System.Runtime.InteropServices;
using Tizen.Flutter.Embedding;

internal class GeneratedPluginRegistrant
{
  {{#cppPlugins}}
    [DllImport("{{libName}}.so")]
    public static extern void {{pluginClass}}RegisterWithRegistrar(
        FlutterDesktopPluginRegistrar registrar);

  {{/cppPlugins}}
    public static void RegisterPlugins(IPluginRegistry registry)
    {
      {{#cppPlugins}}
        {{pluginClass}}RegisterWithRegistrar(
            registry.GetRegistrarForPlugin("{{pluginClass}}"));
      {{/cppPlugins}}
      {{#dotnetPlugins}}
        DotnetPluginRegistry.Instance.AddPlugin(
            new global::{{namespace}}.{{pluginClass}}());
      {{/dotnetPlugins}}
    }
}
''';

/// See: [writeWindowsPluginFiles] in `flutter_plugins.dart`
Future<void> _writeTizenPluginRegistrant(
  TizenProject project,
  List<TizenPlugin> cppPlugins,
  List<TizenPlugin> dotnetPlugins,
) async {
  final context = <String, Object>{
    'cppPlugins': cppPlugins.map((TizenPlugin plugin) => plugin.toMap()),
    'dotnetPlugins': dotnetPlugins.map((TizenPlugin plugin) => plugin.toMap()),
  };

  if (project.isDotnet) {
    await renderTemplateToFile(
      _csharpPluginRegistryTemplate,
      context,
      project.managedDirectory.childFile('GeneratedPluginRegistrant.cs'),
    );
    if (project.isMultiApp) {
      // TODO(swift-kim): Use a single plugin registrant for both projects.
      await renderTemplateToFile(
        _csharpPluginRegistryTemplate,
        context,
        project.serviceManagedDirectory.childFile('GeneratedPluginRegistrant.cs'),
      );
    }
  } else if (!project.usesPrebuiltRunner) {
    await writeCppPluginRegistrant(
      cppPlugins,
      project.managedDirectory.childFile('generated_plugin_registrant.h'),
    );
  }
}

Future<void> writeCppPluginRegistrant(List<TizenPlugin> cppPlugins, File file) {
  return renderTemplateToFile(
    _cppPluginRegistryTemplate,
    <String, Object>{'cppPlugins': cppPlugins.map((TizenPlugin plugin) => plugin.toMap())},
    file,
  );
}

// Reserved for future use.
const _intermediateDotnetPropsTemplate = '''
<?xml version="1.0" encoding="utf-8" standalone="no"?>
<Project ToolsVersion="14.0" xmlns="http://schemas.microsoft.com/developer/msbuild/2003">
</Project>
''';

const _intermediateDotnetTargetsTemplate = '''
<?xml version="1.0" encoding="utf-8" standalone="no"?>
<Project ToolsVersion="14.0" xmlns="http://schemas.microsoft.com/developer/msbuild/2003">
  <ItemGroup>
  {{#dotnetPlugins}}
    <ProjectReference Include="{{filePath}}" />
  {{/dotnetPlugins}}
  </ItemGroup>
</Project>
''';

Future<void> _writeIntermediateDotnetFiles(
  TizenProject project,
  List<TizenPlugin> dotnetPlugins,
) async {
  final context = <String, Object>{
    'dotnetPlugins': dotnetPlugins.map((TizenPlugin plugin) => plugin.toMap()),
  };

  final String projectFileName = project.projectFile!.basename;
  final Directory intermediateDirectory = project.hostAppRoot.childDirectory('obj');
  await renderTemplateToFile(
    _intermediateDotnetPropsTemplate,
    context,
    intermediateDirectory.childFile('$projectFileName.flutter.props'),
  );
  await renderTemplateToFile(
    _intermediateDotnetTargetsTemplate,
    context,
    intermediateDirectory.childFile('$projectFileName.flutter.targets'),
  );

  if (project.isMultiApp) {
    final File? serviceProjectFile = findDotnetProjectFile(project.serviceAppDirectory);
    final String projectFileName = serviceProjectFile!.basename;
    final Directory intermediateDirectory = project.serviceAppDirectory.childDirectory('obj');
    await renderTemplateToFile(
      _intermediateDotnetPropsTemplate,
      context,
      intermediateDirectory.childFile('$projectFileName.flutter.props'),
    );
    await renderTemplateToFile(
      _intermediateDotnetTargetsTemplate,
      context,
      intermediateDirectory.childFile('$projectFileName.flutter.targets'),
    );
  }
}

/// See: _renderTemplateToFile in `flutter_plugins.dart`
Future<void> renderTemplateToFile(String template, Object? context, File file) async {
  final String renderedTemplate = globals.templateRenderer.renderString(template, context);
  await file.create(recursive: true);
  await file.writeAsString(renderedTemplate);
}

/// See: _writeFlutterPluginsList in flutter_plugins.dart
Future<void> _writeAppDepndencyInfo(
  FlutterProject project,
) async {
  YamlMap? packagesFromPubspecLock() {
    final File pubspec = project.directory.childFile('pubspec.lock');
    if (!pubspec.existsSync()) {
      return null;
    }

    Object? contents;
    try {
      contents = loadYaml(pubspec.readAsStringSync());
    } on YamlException catch (err) {
      globals.printTrace('Failed to parse packages from pubspec.lock: $err');
    }
    if (contents == null || contents is! YamlMap) {
      return null;
    }
    final Object? packages = contents['packages'];
    if (packages == null || packages is! YamlMap) {
      return null;
    }
    return packages;
  }

  final tizenProject = TizenProject.fromFlutter(project);
  final File appDepsJson = tizenProject.appDepsFile;
  final List<TizenPlugin> plugins = await findTizenPlugins(project);
  final pluginInfo = <Map<String, Object>>[];
  final YamlMap? packages = packagesFromPubspecLock();
  for (final plugin in plugins) {
    var version = '';
    if (packages != null && packages.containsKey(plugin.name)) {
      final package = packages[plugin.name] as YamlMap;
      if (package.containsKey('version')) {
        version = package['version'] as String;
      }
    }
    pluginInfo.add(<String, Object>{
      'name': plugin.name,
      'version': version,
    });
  }

  final Map<String, Object?> result = <String, Object>{};
  result['info'] = 'This is a generated file; do not edit or check into version control.';
  result['plugins'] = pluginInfo;
  final dart = <String, Object>{};
  dart['version'] = globals.flutterVersion.dartSdkVersion;

  final flutter = <String, Object>{};
  flutter['version'] = globals.flutterVersion.frameworkVersion;
  flutter['revision'] = globals.flutterVersion.frameworkRevisionShort;

  final flutterTizen = <String, Object>{};
  final Directory workingDirectory = globals.fs.directory(Cache.flutterRoot).parent;
  final String frameworkRevision = globals.git
      .logSync(<String>['-n', '1', '--pretty=format:%H'], workingDirectory: workingDirectory.path)
      .stdout
      .trim();
  flutterTizen['revision'] = _shortGitRevision(frameworkRevision);

  final engine = <String, Object>{};
  engine['revision'] = globals.flutterVersion.engineRevisionShort;

  final embedder = <String, Object>{};
  final String revision = globals.cache.getStampFor(kTizenEmbedderStampName) ?? '';
  embedder['revision'] = revision.length > 10 ? revision.substring(0, 10) : revision;

  result['dart'] = dart;
  result['flutter'] = flutter;
  result['flutter-tizen'] = flutterTizen;
  result['engine'] = engine;
  result['embedder'] = embedder;
  result['date_created'] = globals.systemClock.now().toString();

  const encoder = JsonEncoder.withIndent('  ');
  final String formattedJsonString = encoder.convert(result);
  appDepsJson
    ..createSync(recursive: true)
    ..writeAsStringSync(formattedJsonString);
}

/// Source: [_shortGitRevision] in `version.dart`
String _shortGitRevision(String revision) {
  return revision.length > 10 ? revision.substring(0, 10) : revision;
}
