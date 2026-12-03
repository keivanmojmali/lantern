# Coding standards

How code is written in Lantern. They are short on purpose. When a rule and the code disagree, fix one of them in the
same change.

## General

- **Small, single-purpose files.** A type that grows several concerns is split into extensions by concern (see
  `Controller+*.swift`). Web modules are one IIFE each, exposing a small object (`U`, `R`, `C`, `D`, `V`).
- **Pure where possible.** Parsing, matching, formatting and merging are pure functions with no UI, I/O or globals
  (`diff.js`, `Format.swift`, `ReviewState.merge`, `Git.statusPaths`), so unit tests cover them directly.
- **Named constants, not magic numbers.** Limits, timeouts and sizes are named `static let` / `const` with a doc
  comment saying why that value (`Git.maxOutputBytes`, `Client.maxWait`, `D.MAX_CODE_CHARS`).
- **One owner per fact.** The environment is read only in `Env`. File locations come only from `LPaths`/`Store`.
  Payload shapes shared by the app and the CLI live only in `Models.swift`/`Wire.swift`.
- **No new dependencies** without a strong reason. No build step for the web UI; vendor files are checked in.

## Swift

- **No crashes on bad input.** No `try!`, no force unwraps of anything that comes from disk, the socket, git or the
  web view. Decode with `JSON.decode` and handle nil.
- **No silent failures.** A caught error is either returned to the caller as a message (`["error": …]`,
  `Result<_, CLIError>`) or logged with `Log`. `try?` is fine only where nil is the expected, normal outcome
  (e.g. a file that may not exist yet), and then a comment or the name says so.
- **Logging** goes through `Log.<category>` (os.Logger): `app`, `store`, `ipc`, `git`, `web`. Messages are fixed text
  with context as interpolated fields. **Never log user content** (document text, comments, code, file contents);
  file names and error descriptions are fine and are marked `privacy: .public`.
- **Threads.** UI and state on the main thread; git and file reads on the controller's `io` queue, then back to main.
- **Old data keeps loading.** New fields on saved models are optional, so sidecar files written by older builds
  decode (there is a unit test for it).

## JavaScript

- `const`/arrow functions, no frameworks. Build DOM with `U.el`; never put unescaped strings into `innerHTML`
  (use `U.esc`, or highlight.js output, which escapes).
- Talk to native only through `U.post({t, …})`, and only with message types `Controller+Bridge.swift` handles.
- Keep DOM-free helpers in a module that ends with
  `if (typeof module !== 'undefined') module.exports = X;` so node can test it.

## Comments

- Comments say **why**, or what a non-obvious value means; the code says what. A doc comment on each type and on any
  function whose contract is not obvious from its name.
- No commented-out code, no TODOs without an owner and a reason.

## Safety and privacy

- **Read-only toward the user's work.** Never write into a document or a repo. Git commands are read-only and run
  with `GIT_OPTIONAL_LOCKS=0` (see [git-review.md](git-review.md#read-only-git)).
- **Validate at the boundary.** Input from the web view or the socket is untrusted: check types, allowed values and
  that paths stay where they should (`openReviewFile` refuses paths outside the repo).
- **Nothing private in the repo.** No secrets, tokens, team or account ids, internal names or URLs, real customer or
  employer data. Fixtures and screenshots use made-up content. `Config/Local.xcconfig` is gitignored.

## Changes

- Each change: code, a test at the lowest level that sees it ([testing.md](testing.md)), and the docs it makes stale.
- Build both schemes with no warnings, and run `./scripts/unit.sh` (and `./scripts/test.sh` for UI or wiring changes).
