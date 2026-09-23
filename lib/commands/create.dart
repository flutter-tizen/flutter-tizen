// Copyright 2020 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:args/args.dart';
import 'package:flutter_tools/src/base/common.dart';
import 'package:flutter_tools/src/base/context.dart';
import 'package:flutter_tools/src/base/file_system.dart';
import 'package:flutter_tools/src/base/process.dart';
import 'package:flutter_tools/src/base/terminal.dart';
import 'package:flutter_tools/src/base/utils.dart';
import 'package:flutter_tools/src/cache.dart';
import 'package:flutter_tools/src/commands/create.dart';
import 'package:flutter_tools/src/dart/pub.dart';
import 'package:flutter_tools/src/flutter_project_metadata.dart';
import 'package:flutter_tools/src/globals.dart' as globals;
import 'package:flutter_tools/src/project.dart';
import 'package:flutter_tools/src/runner/flutter_command.dart';
import 'package:flutter_tools/src/template.dart';

import '../tizen_project.dart';

const _kAvailablePlatforms = <String>[
  'tizen',
  'ios',
  'android',
  'windows',
  'linux',
  'macos',
  'web',
];

class TizenCreateCommand extends CreateCommand {
  TizenCreateCommand({
    required super.androidContext,
    required super.appleContext,
    required super.templateRenderer,
    required super.toolContext,
    super.net,
    Pub? pub,
    super.verboseHelp,
  }) : super(pub: pub ?? context.get<Pub>()) {
    argParser.addOption(
      'tizen-language',
      allowed: <String>['cpp', 'csharp', 'native'],
      allowedHelp: <String, String>{
        'cpp': 'C++ (performant, but unsupported by TV devices).',
        'csharp': 'C# (universal).',
        'native': 'No Tizen-specific code. The app runs on a prebuilt C++ runner '
            'provided by flutter-tizen. Only for apps.',
      },
      help: 'The language to use for Tizen-specific code. '
          'If not specified, "cpp" is used by default if the project type is '
          '"plugin", otherwise "csharp" is used by default.',
    );
    argParser.addOption(
      'app-type',
      allowed: <String>['ui', 'service', 'multi'],
      allowedHelp: <String, String>{
        'ui': '(default) Generate an application with a graphical user interface '
            'that runs in the foreground.',
        'service': 'Generate a service application that runs in the background.',
        'multi': 'Generate a multi-project application that consists of both UI and service parts.',
      },
      help: 'Select a type of application template.',
    );
  }

  String get appType => stringArg('app-type') ?? 'ui';

  String get tizenLanguage {
    if (argResults!.wasParsed('tizen-language')) {
      return stringArg('tizen-language')!;
    }
    return stringArg('template') == 'plugin' ? 'cpp' : 'csharp';
  }

  Directory get _tizenTemplates =>
      globals.fs.directory(Cache.flutterRoot).parent.childDirectory('templates');

  Directory get _flutterTemplates => globals.fs
      .directory(Cache.flutterRoot)
      .childDirectory('packages')
      .childDirectory('flutter_tools')
      .childDirectory('templates');

  /// See: [CreateCommand._getProjectType] in `create.dart`
  ParsedFlutterTemplateType? get _projectType {
    if (projectDir.existsSync() && projectDir.listSync().isNotEmpty) {
      final ParsedFlutterTemplateType? detected =
          determineTemplateType(extensionTemplateManager: extensionTemplateManager);
      if (detected != null) {
        return detected;
      }
    }
    final String? templateArgument = stringArg('template');
    if (templateArgument != null) {
      return ParsedFlutterTemplateType.fromCliName(
        templateArgument,
        extensionTemplateManager: extensionTemplateManager,
      );
    }
    return null;
  }

  bool get _shouldGeneratePlugin => _projectType == FlutterTemplateType.plugin;

  @override
  void addPlatformsOptions({
    ArgParser? parser,
    String? customHelp,
    required Map<String, String> allowedHelp,
  }) {
    (parser ?? argParser).addMultiOption(
      'platforms',
      help: customHelp,
      aliases: <String>['platform'],
      defaultsTo: _kAvailablePlatforms,
      allowed: _kAvailablePlatforms,
      allowedHelp: <String, String>{
        ...allowedHelp,
        'tizen': 'generate Tizen project files',
      },
    );
  }

  @override
  Future<int> renderTemplate(
    String templateName,
    Directory directory,
    Map<String, Object?> context, {
    bool overwrite = false,
    bool printStatusWhenWriting = true,
  }) async {
    // Disables https://github.com/flutter/flutter/pull/59706 by setting
    // templateManifest to null.
    final Template template = await Template.fromName(
      templateName,
      fileSystem: globals.fs,
      logger: globals.logger,
      templateRenderer: globals.templateRenderer,
      templateManifest: null,
    );
    return template.render(
      directory,
      context,
      overwriteExisting: overwrite,
      printStatusWhenWriting: printStatusWhenWriting,
    );
  }

  @override
  Future<int> renderMerged(
    List<String> names,
    Directory directory,
    Map<String, Object?> context, {
    bool overwrite = false,
    bool printStatusWhenWriting = true,
  }) async {
    // Disables https://github.com/flutter/flutter/pull/59706 by setting
    // templateManifest to null.
    final Template template = await Template.merged(
      names,
      directory,
      fileSystem: globals.fs,
      logger: globals.logger,
      templateRenderer: globals.templateRenderer,
      templateManifest: <Uri>{},
    );
    return template.render(
      directory,
      context,
      overwriteExisting: overwrite,
      printStatusWhenWriting: printStatusWhenWriting,
    );
  }

  /// See: [CreateCommand._generateMethodChannelPlugin] in `create.dart`
  @override
  Future<int> generateApp(
    List<String> templateNames,
    Directory directory,
    Map<String, Object?> templateContext, {
    bool overwrite = false,
    bool pluginExampleApp = false,
    bool printStatusWhenWriting = true,
    bool generateMetadata = true,
    FlutterTemplateType? projectType,
  }) async {
    if (pluginExampleApp) {
      // Reset to the updated identifier for the example app.
      templateContext['tizenIdentifier'] = templateContext['androidIdentifier'];
      // Example app is always generated in C#.
      templateContext['tizenLanguage'] = 'csharp';
    }

    return super.generateApp(
      templateNames,
      directory,
      templateContext,
      overwrite: overwrite,
      pluginExampleApp: pluginExampleApp,
      printStatusWhenWriting: printStatusWhenWriting,
      generateMetadata: generateMetadata,
      projectType: projectType,
    );
  }

  @override
  Map<String, Object?> createTemplateContext({
    required String organization,
    required String projectName,
    required String titleCaseProjectName,
    String? projectDescription,
    String? androidLanguage,
    String? iosDevelopmentTeam,
    required String flutterRoot,
    required String dartSdkVersionBounds,
    String? agpVersion,
    String? kotlinVersion,
    String? gradleVersion,
    bool withPlatformChannelPluginHook = false,
    bool withSwiftPackageManager = false,
    bool withFfiPluginHook = false,
    bool withFfiPackage = false,
    bool withEmptyMain = false,
    bool ios = false,
    bool android = false,
    bool web = false,
    bool linux = false,
    bool macos = false,
    bool windows = false,
    bool darwin = false,
    bool implementationTests = false,
  }) {
    final Map<String, Object?> context = super.createTemplateContext(
      organization: organization,
      projectName: projectName,
      titleCaseProjectName: titleCaseProjectName,
      projectDescription: projectDescription,
      androidLanguage: androidLanguage,
      iosDevelopmentTeam: iosDevelopmentTeam,
      flutterRoot: flutterRoot,
      dartSdkVersionBounds: dartSdkVersionBounds,
      agpVersion: agpVersion,
      kotlinVersion: kotlinVersion,
      gradleVersion: gradleVersion,
      withPlatformChannelPluginHook: withPlatformChannelPluginHook,
      withSwiftPackageManager: withSwiftPackageManager,
      withFfiPluginHook: withFfiPluginHook,
      withFfiPackage: withFfiPackage,
      withEmptyMain: withEmptyMain,
      ios: ios,
      android: android,
      web: web,
      linux: linux,
      macos: macos,
      windows: windows,
      darwin: darwin,
      implementationTests: implementationTests,
    );
    context['tizen'] = true;
    context['tizenIdentifier'] = context['androidIdentifier'];
    context['tizenLanguage'] = tizenLanguage;
    context['tizenNamespace'] = _createNamespaceName(projectName);
    return context;
  }

  @override
  Future<void> validateCommand() async {
    await super.validateCommand();

    final String template = stringArg('template') ?? 'app';

    if (template != 'app' && argResults!.wasParsed('app-type')) {
      throwToolExit(
          '--app-type=$appType and --template=$template cannot be provided at the same time.');
    }

    if (template == 'plugin_ffi' || template == 'package_ffi') {
      throwToolExit('Creating an FFI plugin or package is not yet supported.');
    }

    if (tizenLanguage == 'native' &&
        (_projectType ?? FlutterTemplateType.app) != FlutterTemplateType.app) {
      throwToolExit('--tizen-language=native is only supported for apps.');
    }

    final templateName = template == 'app' ? '$appType-app' : template;
    if (!_tizenTemplates.childDirectory(templateName).childDirectory(tizenLanguage).existsSync()) {
      throwToolExit('Could not locate a template: $templateName/$tizenLanguage');
    }
  }

  /// See: [CreateCommand.runCommand] in `create.dart`
  Future<FlutterCommandResult> _runCommand() async {
    final bool hadTizen = projectDir.childDirectory('tizen').existsSync();
    final FlutterCommandResult result = await super.runCommand();
    if (result != FlutterCommandResult.success()) {
      return result;
    }

    if (_shouldGeneratePlugin) {
      // Generate .csproj.user file if the plugin is a dotnet project.
      final FlutterProject project = FlutterProject.fromDirectory(projectDir);
      final tizenProject = TizenProject.fromFlutter(project);
      if (tizenProject.existsSync() && tizenProject.isDotnet) {
        updateDotnetUserProjectFile(tizenProject.projectFile!);
      }

      if (!hadTizen &&
          projectDir.childFile('lib/${projectName}_method_channel.dart').existsSync()) {
        globals.printStatus(
          'If your Dart plugin uses MethodChannel, adapt the generated Tizen handler to its '
          'channel name and methods before running the example. The new Tizen template uses Pigeon.',
          color: TerminalColor.yellow,
        );
      }

      final String relativePluginPath =
          globals.fs.path.normalize(globals.fs.path.relative(projectDirPath));
      globals.printStatus(
        'Make sure your $relativePluginPath/pubspec.yaml contains the following lines.',
        color: TerminalColor.yellow,
      );
      final Map<String, Object?> templateContext = createTemplateContext(
        organization: '',
        projectName: projectName,
        titleCaseProjectName: '',
        flutterRoot: '',
        dartSdkVersionBounds: '',
      );
      if (templateContext['tizenLanguage'] == 'csharp') {
        globals.printStatus(
          '\nflutter:\n'
          '  plugin:\n'
          '    platforms:\n'
          '      tizen:\n'
          '        namespace: ${templateContext['tizenNamespace']}\n'
          '        pluginClass: ${templateContext['pluginClass']}\n'
          '        fileName: ${templateContext['pluginClass']}.csproj',
          color: TerminalColor.blue,
        );
      } else if (templateContext['tizenLanguage'] == 'cpp') {
        globals.printStatus(
          '\nflutter:\n'
          '  plugin:\n'
          '    platforms:\n'
          '      tizen:\n'
          '        pluginClass: ${templateContext['pluginClass']}\n'
          '        fileName: ${projectName}_plugin.h',
          color: TerminalColor.blue,
        );
      }
      globals.printStatus('');
    }

    return result;
  }

  /// See:
  /// - [CreateCommand._generateMethodChannelPlugin] in `create.dart`
  /// - [Template.render] in `template.dart`
  @override
  Future<FlutterCommandResult> runCommand() async {
    if (argResults!.rest.isEmpty) {
      return super.runCommand();
    }

    final List<String> platforms = stringsArg('platforms');
    bool shouldRenderTizenTemplate = platforms.contains('tizen');
    if (_shouldGeneratePlugin && !argResults!.wasParsed('platforms')) {
      shouldRenderTizenTemplate = false;
    }
    if (!shouldRenderTizenTemplate) {
      return super.runCommand();
    }

    _runGitClean(_flutterTemplates);
    try {
      // The template directory that the flutter tools search for available
      // templates cannot be overriden because the implementation is private.
      // So we have to copy Tizen templates into the directory manually.
      await _copyTizenTemplatesToFlutter();

      return await _runCommand();
    } finally {
      _runGitClean(_flutterTemplates);
    }
  }

  Future<void> _copyTizenTemplatesToFlutter() async {
    // Copy application template to the flutter_tools/templates directory.
    // Even if the requested template type is plugin, an app template is
    // required for generating the example app.
    final Directory appTemplate = _tizenTemplates.childDirectory('$appType-app');
    _copyDirectoryIfExists(
      appTemplate.childDirectory('cpp'),
      _flutterTemplates.childDirectory('app').childDirectory('tizen-cpp.tmpl'),
    );
    _copyDirectoryIfExists(
      appTemplate.childDirectory('csharp'),
      _flutterTemplates.childDirectory('app').childDirectory('tizen-csharp.tmpl'),
    );
    _copyDirectoryIfExists(
      appTemplate.childDirectory('native'),
      _flutterTemplates.childDirectory('app').childDirectory('tizen-native.tmpl'),
    );
    _copyDirectoryIfExists(
      appTemplate.childDirectory('lib'),
      _flutterTemplates.childDirectory('app').childDirectory('lib'),
    );

    // Copy plugin template to the flutter_tools/templates directory.
    final Directory pluginTemplate = _tizenTemplates.childDirectory('plugin');
    _copyDirectoryIfExists(
      pluginTemplate.childDirectory('cpp'),
      _flutterTemplates.childDirectory('plugin').childDirectory('tizen-cpp.tmpl'),
    );
    _copyDirectoryIfExists(
      pluginTemplate.childDirectory('csharp'),
      _flutterTemplates.childDirectory('plugin').childDirectory('tizen-csharp.tmpl'),
    );

    // Apply patches if found.
    for (final template in <Directory>[
      appTemplate,
      pluginTemplate,
      _tizenTemplates.childDirectory('module'),
    ]) {
      for (final File file in template.listSync().whereType<File>()) {
        if (file.basename.endsWith('.patch')) {
          _runGitApply(_flutterTemplates, file);
        }
      }
    }
  }

  void _copyDirectoryIfExists(Directory source, Directory target) {
    if (source.existsSync()) {
      copyDirectory(source, target);
    }
  }

  void _runGitClean(Directory directory) {
    RunResult result = globals.git.runSync(
      <String>['checkout', '--', '.'],
      workingDirectory: directory.path,
    );
    if (result.exitCode != 0) {
      throwToolExit('Failed to run git checkout: ${result.stderr}');
    }
    result = globals.git.runSync(
      <String>['clean', '-df', '.'],
      workingDirectory: directory.path,
    );
    if (result.exitCode != 0) {
      throwToolExit('Failed to run git clean: ${result.stderr}');
    }
  }

  void _runGitApply(Directory directory, File patchFile) {
    final RunResult result = globals.git.runSync(
      <String>['apply', '--whitespace=fix', patchFile.path],
      workingDirectory: directory.path,
    );
    if (result.exitCode != 0) {
      throwToolExit('Failed to run git apply: ${result.stderr}');
    }
  }
}

String _createNamespaceName(String name) {
  final String camelizedName = camelCase(name);
  return camelizedName[0].toUpperCase() + camelizedName.substring(1);
}
