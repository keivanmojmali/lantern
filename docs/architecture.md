# Architecture

Lantern is two executables built from one xcodegen project, plus a web UI bundled in the app.

```mermaid
flowchart LR
  C[Claude Code] -- MCP over stdio --> M["lantern mcp<br/>(CLI binary)"]
  T[Terminal] -- "lantern open / review …" --> M
  M -- "JSON lines over ~/.lantern/lantern.sock" --> A[Lantern.app]
  A -- "evaluateJavaScript: Lantern.*" --> W["Web view<br/>Resources/web"]
  W -- "postMessage {t: …}" --> A
  A -- read-only --> G[(git)]
  A -- sidecar JSON, settings.db --> D[("~/.lantern")]
```

## The pieces

| Part | Where | Does |
| --- | --- | --- |
| App | `Sources/App` | AppKit window with one WKWebView. Watches open files, runs git, owns all state, serves the socket. |
| CLI and MCP server | `Sources/CLI` | `lantern <cmd>` sends one request to the app (launching it if needed). `lantern mcp` is the MCP stdio server: each tool call becomes the same socket request. |
| Shared | `Sources/Shared` | Compiled into both: paths and env (`Env`), logging (`Log`), JSON helpers, settings, sidecar store, the socket framing (`IPC`) and the typed models both sides exchange (`Models`, `Wire`). |
| Web UI | `Resources/web` | Vanilla JS, no build step. `util.js` (U), `render.js` (R, markdown), `comments.js` (C, highlight comments), `diff.js` (D, pure diff helpers), `review.js` (V, git review), `app.js` (tabs, bridge entry points). Vendor libraries are checked in under `vendor/`. |

### App files

- `Controller.swift` holds the state (open plans, reviews, watchers). Its extensions split the work:
  `+Bridge` (messages from the web view), `+IPC` (requests from the CLI), `+Plans` (markdown documents),
  `+Review` (git reviews), `+System` (macOS permissions, dialogs, appearance), `+Zoom` (the zoom control in the
  title bar and the View menu).
- Zoom is the web view's page zoom, so everything scales together. The control is native, in the title bar, because
  the title bar sits over the top of the web view and would take a page button's clicks. The page only gets the
  factor (`Lantern.setZoom`) so its title-bar strip keeps the native height. The stepping rules are in
  `Sources/Shared/Zoom.swift` and unit-tested.
- `Git.swift` runs git and parses its output. `Editor.swift` resolves `file:line` references and opens the editor.
- `IPCServer.swift` accepts socket connections and hands each request to the controller on the main thread.

## Flows

**Opening a document.** The CLI resolves the path (`Store.resolve`) and sends `{"cmd":"open"}`. The app reads the file,
starts a watcher and calls `Lantern.update(plan)` in the web view. Each later change on disk sends the new content;
the web view diffs the blocks and makes the changed ones glow.

**Talking back.** Answers, highlight comments and review comments are typed in the web view, posted to the app
(`{t:'answer'}`, `{t:'comments'}`, `{t:'reviewState'}`) and saved as sidecar JSON in the data folder, keyed by a hash of
the document path or review key. Claude reads them with `lantern answers|comments|review-comments` (or the MCP
tools), which the app answers from the same state; `Sources/CLI/Format.swift` turns them into the text Claude sees.

**Git review.** See [git-review.md](git-review.md).

## Where state lives

| What | Where |
| --- | --- |
| Socket | `~/.lantern/lantern.sock` |
| Settings (appearance, editor, diff view, whitespace, zoom) | `~/.lantern/settings.db` (SQLite, `Sources/Shared/Settings.swift`) |
| Answers, comments, review state | `~/.lantern/data/<hash>.{answers,comments,review}.json` (the `dataFolder` setting moves it) |

`LANTERN_HOME` moves all of it (the tests point it at a temp folder). `Env` (`Sources/Shared/Env.swift`) is the only
code that reads environment variables, and lists every one.

Settings without UI are set directly, e.g.

    sqlite3 ~/.lantern/settings.db "INSERT OR REPLACE INTO settings VALUES('editor', 'code -g {path}:{line}')"

## Wire contracts

- **Socket:** one JSON object per line each way. A request has `cmd`; a reply has `message`, a data field, or `error`.
  Reply payloads that the CLI decodes are typed in `Sources/Shared/Wire.swift`, so both sides share one definition.
- **Native → web:** `Lantern.<fn>(json…)` calls, defined in `app.js`. Values are spliced with `JSON.literal`, never by
  string concatenation.
- **Web → native:** `U.post({t, …})`, handled in `Controller+Bridge.swift`. An unknown `t` is logged and ignored.
  Anything that reaches the file system (open a file, change a setting) is checked natively: paths must stay inside the
  reviewed repo, and settings are limited to `SettingsDB.webWritable`.
