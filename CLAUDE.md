# Lantern

A small native macOS markdown viewer and local git reviewer that Claude Code drives over MCP. It is a personal tool:
nothing here ships to anyone else, and nothing private goes into it (see "Never" below).

Read the doc for what you are about to touch before you edit:

| You need… | Read |
| --- | --- |
| How the pieces fit: app, CLI/MCP, socket, web view, data folder | [docs/architecture.md](docs/architecture.md) |
| How code is written here: constants, logging, errors, comments, the bridge | [docs/coding-standards.md](docs/coding-standards.md) |
| The git review (diff viewer, line comments, threads with Claude) | [docs/git-review.md](docs/git-review.md) |
| Running and writing tests | [docs/testing.md](docs/testing.md) |
| What the user sees, install, CLI usage | [README.md](README.md) |

## Build and test

    xcodegen generate
    for s in Lantern lantern; do xcodebuild -project Lantern.xcodeproj -scheme $s -configuration Debug -derivedDataPath build build -quiet; done
    ./scripts/unit.sh      # fast, no app: web helpers under node, Swift models/format/git
    ./scripts/test.sh      # end-to-end: launches a hidden test instance of the app
    ./scripts/install.sh   # builds Release, installs, smoke-tests

`test.sh` and `install.sh` start a Lantern instance (off-screen, isolated data folder). Ask before running them if the
user may be using Lantern at that moment; `unit.sh` never launches anything.

## Rules

- **Docs move with the code.** A change to behaviour, a wire message, a CLI flag, an MCP tool or a setting updates the
  matching doc above in the same change. Code wins over a stale doc: fix the doc.
- **Every change gets a test** at the lowest level that can see it (unit first, end-to-end for UI and wiring).
- **The build stays simple:** xcodegen, xcodebuild and the scripts in `scripts/`. No containers, no package managers
  beyond what Xcode ships, no network at build or run time.
- **Never** put anything private in this repo: no employer, product, customer or project names, internal URLs, ticket
  ids, real repo contents, tokens, team ids or account ids. Fixtures and demo docs use made-up data.
  `Config/Local.xcconfig` (signing team) is gitignored: never print or commit its values.
- **Never write to the user's files or repos.** Comments, answers and review state live in the data folder; git is
  read-only (see [docs/git-review.md](docs/git-review.md#read-only-git)).
