# lumide_jaspr

Jaspr web framework support for [Lumide](https://lumide.dev/) IDE.

Project management, `jaspr daemon` serve/stop, debugging, builds and migrations for Jaspr apps.

## Features

- **Project detection** — activates for workspaces with a `pubspec.yaml`, at the top or in a subfolder; recognizes Jaspr via `dependencies.jaspr` or a top-level `jaspr:` key
- **New Project dialog** — Static Site, Server-Rendered Site, Client App and Documentation Site templates in Lumide's **New Project** dialog, with routing, Flutter and backend choices
- **CLI tools** — Doctor, Clean (optionally stopping runaway processes), Build, Migrate, Update CLI, New Project; output streams to the **Jaspr Tools** output channel
- **Convert HTML** — turns the HTML selected in the editor into Jaspr components (`jaspr convert-html`)
- **Serve & Debug** — starts `jaspr daemon`, streams logs to the **Jaspr** output channel
- **Debug attach** — on Debug, attaches a Lumide debug session to the server (`server.started`) or the browser app (`client.debugPort`), as `jaspr.debugTarget` picks
- **Reload from Lumide** — when Lumide asks to reload a running Jaspr app, such as after an agent changed the code, the browser app restarts (`client.restart`)
- **Launch configs** — Run/Debug provider with schema; imports existing `type: jaspr` launch configurations
- **Status bar** — running/stopped state, build progress and Stop Jaspr control, in workspaces with a Jaspr project; click it for the Jaspr tools menu
- **Dart snippets** — Jaspr component/HTML/event prefixes in `.dart` files
- **Import assist** — on save (or via command), add missing and remove unused managed `jaspr` / `dom` / `client` / `server` / `jaspr_router` imports (via shared `lumide_import_assist`)

## Requirements

- [Lumide](https://lumide.dev/) IDE **0.25.0** or later (`lumide_api` 1.14)
- Dart SDK on `PATH`
- Jaspr CLI (`jaspr`) on `PATH` — install with:

```bash
dart pub global activate jaspr_cli
```

Minimum CLI version: **0.23.0**

## Load in Lumide

1. Open Lumide → **Plugins** pane
2. **Load Local Plugin**
3. Select this package's directory

Or install from pub.dev when published.

## Commands

| Command | Description |
| --- | --- |
| Jaspr: New Project | Scaffold a project from curated templates (also in Lumide's **New Project** dialog) |
| Jaspr: Serve | Start `jaspr daemon` (run, no debugger) |
| Jaspr: Debug | Start daemon and attach the debugger to the server or the browser app (`jaspr.debugTarget`) |
| Jaspr: Stop | Shut down the daemon and debug sessions |
| Jaspr: Open in Browser | Open the site being served |
| Jaspr: Build | Run `jaspr build`: JavaScript or WebAssembly, and the server target in server mode |
| Jaspr: Migrate | Preview `jaspr migrate --dry-run`, then apply it after confirmation |
| Jaspr: Convert HTML to Jaspr | Convert the selected HTML to Jaspr components; replaces the selection in a Dart file |
| Jaspr: Doctor | Run `jaspr doctor`, with or without a project |
| Jaspr: Clean | Run `jaspr clean`, optionally with `--kill` to stop runaway processes (macOS and Linux) |
| Jaspr: Update CLI | Run `jaspr update` |
| Jaspr: Tools Menu | The status bar menu: Serve, Debug, Stop, Open in Browser, Build, Clean, Migrate, Doctor, Update CLI |
| Jaspr: Ensure Imports | Sync managed Jaspr imports for the active file (add + remove unused) |

New Project, Doctor and Update CLI also work before a Jaspr project is open.

## Configuration

| Key | Default | Description |
| --- | --- | --- |
| `jaspr.logEntryLimit` | `5000` | Max lines in the Jaspr output channel |
| `jaspr.autoImportOnSave` | `false` | Sync Jaspr imports when saving `.dart` files |
| `jaspr.removeUnusedImportsOnSave` | `false` | With auto-import on save, also drop unused managed Jaspr imports |
| `jaspr.debugTarget` | `auto` | What Debug attaches to: `auto` (the server, or the browser app without one), `server` or `client` |

## Imports

### Snippet / save assist (this plugin)

Text snippets do not go through Dart completion, so they do not trigger LSP auto-import. After inserting a snippet (or when symbols change), run **Jaspr: Ensure Imports**, or turn on `jaspr.autoImportOnSave` to sync on **save**. `jaspr.autoImportOnSave` and `jaspr.removeUnusedImportsOnSave` are both off by default. Markers in comments and strings are ignored, and generated files (`*.g.dart`, `*.options.dart`, …) and part files are left alone.

Heuristics may **add** or **remove** these managed imports (not a full Organize Imports for every package):

| Import | Typical triggers |
| --- | --- |
| `package:jaspr/jaspr.dart` | `StatelessComponent`, `BuildContext`, `Component.*`, `@client`, … |
| `package:jaspr/dom.dart` | `div(`, `a(`, `text(`, `events(`, `@css`, … |
| `package:jaspr/client.dart` | `ClientApp`, `runApp(` in `*.client.dart`, … (never in `*.server.dart`) |
| `package:jaspr/server.dart` | `Document(`, `serveApp(`, `runApp(` in `*.server.dart`, … (never in `*.client.dart`) |
| `package:jaspr_router/jaspr_router.dart` | `Route(`, `Router(`, `Link(`, … |
| `package:jaspr_flutter_embed/...` | Flutter embed markers |
| `package:jaspr_test/...` | `testComponents` in `*_test.dart` |

Rare APIs outside the heuristic table may keep an “unused” import or, less often, drop one still needed — turn off `jaspr.removeUnusedImportsOnSave` if that happens.

### Dart LSP auto-import (Lumide host)

General Dart auto-import (like Dart-Code’s `dart.autoImportCompletions`) comes from Lumide’s **analysis_server** when completion / quick fix can apply `workspace/applyEdit`. Prefer completing a symbol from the suggestion list if you want the host to insert the import. Full unused-import cleanup for non-Jaspr packages also belongs to the Dart language tools / Organize Imports when available.

## Snippets

Type a prefix in a `.dart` file and accept the completion:

| Prefix | Inserts |
| --- | --- |
| `jstless` | `StatelessComponent` |
| `jstful` | `StatefulComponent` |
| `jhtml` | HTML component call |
| `jtext` | `.text('...')` |
| `jstyls` | `@css` styles list |
| `jevt` | Event handler map |
| `jclick` | `onClick` event handler |
| `jinherited` | `InheritedComponent` + `of(context)` |
| `jasync` | `AsyncStatelessComponent` |
| `jclient` | `@client` `StatelessComponent` |
| `jfragment` | `.fragment([...])` |
| `jroute` | `jaspr_router` `Route` |
| `ja` | Anchor / link |

## Launch schema

Configurations support:

- `cwd` — working directory
- `args` — forwarded to `jaspr daemon` (e.g. `["--release"]`)
- `env` — environment variables

## Credits

Built for Lumide using the [Jaspr](https://github.com/schultek/jaspr) framework and CLI. Serve/debug workflow and core snippet prefixes adapted from the Jaspr editor tooling by [schultek](https://github.com/schultek). See [NOTICE](NOTICE) for details.

The Jaspr logo in `assets/` comes from the [Jaspr repository](https://github.com/schultek/jaspr/tree/main/assets) (MIT, The Jaspr Authors) and identifies Jaspr in Lumide.

## License

MIT. See [LICENSE](LICENSE).
