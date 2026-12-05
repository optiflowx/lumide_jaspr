// commands
const String cmdJasprDoctor = 'jaspr.doctor';
const String cmdJasprClean = 'jaspr.clean';
const String cmdJasprCreate = 'jaspr.create';
const String cmdJasprServe = 'jaspr.serve';
const String cmdJasprStop = 'jaspr.stop';
const String cmdJasprDebug = 'jaspr.debug';
const String cmdJasprTools = 'jaspr.tools';
const String cmdJasprCleanForContext = 'jaspr.context.clean';
const String cmdJasprDoctorForContext = 'jaspr.context.doctor';
const String cmdJasprCreateForContext = 'jaspr.context.create';
const String cmdJasprEnsureImports = 'jaspr.ensureImports';
const String cmdJasprBuild = 'jaspr.build';
const String cmdJasprMigrate = 'jaspr.migrate';
const String cmdJasprConvertHtml = 'jaspr.convertHtml';
const String cmdJasprUpdate = 'jaspr.update';
const String cmdJasprOpenInBrowser = 'jaspr.openInBrowser';

/// Every command's title, as `plugin.yaml` lists it.
const Map<String, String> jasprCommandTitles = {
  cmdJasprDoctor: 'Jaspr: Doctor',
  cmdJasprClean: 'Jaspr: Clean',
  cmdJasprCreate: 'Jaspr: New Project',
  cmdJasprServe: 'Jaspr: Serve',
  cmdJasprStop: 'Jaspr: Stop',
  cmdJasprOpenInBrowser: 'Jaspr: Open in Browser',
  cmdJasprDebug: 'Jaspr: Debug',
  cmdJasprBuild: 'Jaspr: Build',
  cmdJasprMigrate: 'Jaspr: Migrate',
  cmdJasprConvertHtml: 'Jaspr: Convert HTML to Jaspr',
  cmdJasprUpdate: 'Jaspr: Update CLI',
  cmdJasprTools: 'Jaspr: Tools Menu',
  cmdJasprEnsureImports: 'Jaspr: Ensure Imports',
  cmdJasprCleanForContext: 'Jaspr: Clean Here',
  cmdJasprDoctorForContext: 'Jaspr: Doctor Here',
  cmdJasprCreateForContext: 'Jaspr: New Project Here',
};

/// The title of command [id].
String commandTitle(String id) => jasprCommandTitles[id] ?? id;

/// The title of command [id] without its `Jaspr: ` prefix, for the Jaspr
/// menu.
String shortCommandTitle(String id) =>
    commandTitle(id).replaceFirst('Jaspr: ', '');

const String launchProviderJaspr = 'jaspr';
const String launchConfigCurrent = 'current';

// configuration
const String confLogEntryLimit = 'jaspr.logEntryLimit';
const int defaultLogEntryLimit = 5000;
const String confAutoImportOnSave = 'jaspr.autoImportOnSave';
const bool defaultAutoImportOnSave = false;
const String confRemoveUnusedImportsOnSave = 'jaspr.removeUnusedImportsOnSave';
const bool defaultRemoveUnusedImportsOnSave = false;
const String confDebugTarget = 'jaspr.debugTarget';
const String debugTargetAuto = 'auto';
const String debugTargetServer = 'server';
const String debugTargetClient = 'client';
const String defaultDebugTarget = debugTargetAuto;

// output
const String channelJaspr = 'Jaspr';

// icons
const String iconZap = 'zap';
const String iconPlay = 'play';
const String iconBug = 'bug';
const String iconStop = 'stop';
const String iconGlobe = 'globe';
const String iconTerminal = 'terminal';
const String iconExternalLink = 'external-link';
const String iconHammer = 'hammer';
const String iconTrash = 'trash';
const String iconWand = 'wand-sparkles';
const String iconStethoscope = 'stethoscope';
const String iconUpgrade = 'circle-arrow-up';

// assets
const String assetIconJaspr = 'assets/jaspr.svg';
const String assetIconJasprSolid = 'assets/jaspr_solid.svg';

// CLI
const String minimumJasprVersion = '0.23.0';
const String scriptSupervise = 'bin/supervise.dart';
const String packageNameRegexSource = r'^[a-z][a-z0-9_]*$';
