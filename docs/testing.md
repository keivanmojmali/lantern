# Testing

Two layers. Write the test at the lowest layer that can see the change.

| Layer | Run | Covers | Launches the app |
| --- | --- | --- | --- |
| Unit | `./scripts/unit.sh` | Web helpers (`tests/unit/web/*.test.js`, node's built-in runner) and Swift models, formatting, git parsing and a throwaway-repo review (`tests/unit/swift/main.swift`) | No |
| End-to-end | `./scripts/test.sh` | The real app and CLI: rendering, tabs, MCP, answers, comments, the git review UI, Claude's replies | Yes, hidden |

## Unit tests

- **Web:** `node --test`, no browser. Only DOM-free modules are tested this way (`diff.js`, parts of `util.js`); each
  exports itself for node at the bottom of the file.
- **Swift:** `unit.sh` compiles `tests/unit/swift/main.swift` with `Sources/Shared`, `Sources/App/Git.swift` and
  `Sources/CLI/Format.swift` using `swiftc`, then runs it. It is a plain executable with `check`/`eq` helpers (no
  XCTest target, so the project stays one app and one CLI). Its scratch files, `LANTERN_HOME` included, go to a fresh
  per-user temp folder that is deleted at the end. The git tests build a small repo there and never touch a real one.
- To add a Swift test, add a `do { … }` block in the matching `// MARK:` section. Code that needs AppKit or the web
  view belongs in the end-to-end suite instead.

## End-to-end tests

`scripts/test.sh` starts the Debug app with `LANTERN_TEST=1` and a temp `LANTERN_HOME`. Test mode makes the window
impossible to see: fully transparent, click-through, behind every other window and past the left edge of every
display (`Sources/Shared/TestWindow.swift`, unit-tested; it stays there through resizes and `--center`). WebKit's
occlusion detection is off, so the page still renders and snapshots work. The app runs as an accessory (no Dock
icon, no focus steal), starts a new instance rather than using a running one, and enables the CLI's `eval` command so
the script can query and drive the DOM. It never touches your own Lantern instance or `~/.lantern`.

- Assertions are `check "<name>" '<bash test>'`; `ev "<js>"` evaluates in the web view and prints the result.
- Fixtures are copied from `tests/fixtures` to a temp folder; the git review builds its own repo with a local bare
  remote. Nothing outside the temp folders is touched.
- Screenshots go to `tests/screenshots/` (reviewed by eye, not compared).
- Selectors the suite relies on are part of the UI contract. Rename a class, and update the suite in the same change.

## Before calling a change done

1. Both schemes build with no warnings.
2. `./scripts/unit.sh` passes.
3. For UI, bridge or CLI changes: `./scripts/test.sh` passes.
