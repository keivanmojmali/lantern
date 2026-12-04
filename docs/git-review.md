# Git review

A local diff view of a branch, laid out like an editor's source-control view: the changed files as a folder tree on the
left, every file's diff on the right. You comment on lines, and Claude reads the comments, fixes things and replies in
the thread. It shows the branch's most current changes, works before or after pushing, and never writes to the repo.

    lantern review [dir] [--base REF] [--scope all|committed|pushed] [--file F] [--focus]
    lantern review-comments [dir] [--wait N]
    lantern review-reply <id> [text...] [--resolve|--reopen] [--repo DIR]

MCP: `lantern_review` (with `scope` and `file`), `lantern_review_comments`, `lantern_review_reply`.

## What is reviewed

Everything is measured from the **merge base**, where the branch left the default branch. The default branch is
`origin/HEAD` when the repo declares one (`git remote set-head origin --auto` sets it). Otherwise, of `origin/main`,
`origin/master`, `origin/develop`, `origin/trunk`, `main` and `master`, it takes the one that exists with the fewest
commits ahead, so a stale branch doesn't win. If none fits, it uses the upstream branch. `--base REF` overrides all of
this. On the default branch with nothing committed ahead, the base is HEAD, so only uncommitted work shows.

A switch at the top of the left column picks the view. Opening from the CLI or MCP sets it (`--scope`, default **All
code**); a live refresh keeps whichever one you are on.

| View | Old side → new side | Includes |
| --- | --- | --- |
| **All code** (default) | merge base → working tree | commits, staged and unstaged edits, and untracked files (capped, see `Git.maxUntrackedFiles`) |
| **Committed** | merge base → HEAD | only what is committed |
| **Pushed** | where the pushed branch left the base → the pushed branch | only what the remote has. Empty until the first push |

The pushed branch is the branch's push destination (`@{push}`), else `origin/<branch>`. It is ignored when it is the
base itself. The header says how many commits the branch has, how many are not pushed yet and how many files have
uncommitted changes.

The view follows the repo. Refresh compares a fingerprint (`Git.signature`) of:
- HEAD;
- the remote refs;
- the size and modification time of every changed file.

Editing a file that was already modified therefore counts as a change. On a change, the open view reloads in place and
keeps its scroll position. A diff that arrives while you are typing a comment waits until the editor closes.

## Using it

| Do | How |
| --- | --- |
| Pick what to show | **All code / Committed / Pushed** in the left column |
| Hide or show the file tree | The ▯ button at the left of the diff's toolbar, or `t` (saved as `reviewTree`) |
| Resize the file tree | Drag its right edge (up to half the review's width); double-click the edge for the default width (saved as `reviewTreeWidth`) |
| Go to a file | Click it in the tree (the file at the top of the diff is highlighted as you scroll); `n` / `p` for the next / previous file |
| Fold a folder | Click it in the tree. A folder holding only one folder shows as one row (`src/app`) |
| Mark a file viewed | **Viewed** in its header, or `v` for the current file. It folds away and is ticked in the tree, and unticks itself when that file's diff changes |
| Fold a file | Click its header |
| Unified or split diff | **Layout: Unified / Split** in the settings drawer: the gear right of the zoom control, or ⌘, (saved as the `diffView` setting) |
| Ignore whitespace-only changes | **Hide whitespace** in the settings drawer (git `-w`; saved as `diffWhitespace`) |
| Resize the split halves | Drag the line between them; double-click it to center it. Every file follows (saved as `diffSplit`, 20–80%) |
| Read a long line | Unified: scroll the file sideways (shift+wheel or a trackpad swipe). Split: each half scrolls on its own, with the scrollbar under it or a swipe over it, and the line numbers stay put. **Wrap long lines** in the settings drawer (or ⌥⌘Z) wraps lines instead; it is the same `wrap` setting as the markdown code blocks |
| Open a file in your editor | **Open** next to its name (at its first change), or alt-click a line number (at that line) |
| Comment on lines | Select the code (one word or many lines) and press **💬 Comment**: it covers every line the selection takes text from (same file). In split view only the new code, the right half, can be selected |
| Comment on a line | Click its line number |
| Comment on a range | Click the first line number, shift-click the last (same file) |
| Reply, resolve, edit, delete | Buttons on the comment |
| See every comment | The **Comments** tab in the left column. Click one to jump to it, switching to the view it was left in if needed |
| Hand the comments to Claude | **Done** at the bottom of the left column |

The tree marks each file's status with a letter: **M** modified, **A** added, **D** deleted, **R** renamed, **U** untracked.
In the diff, changed lines are tinted and the words that changed within a changed line are marked more strongly. A
separator between hunks says how many unchanged lines are hidden and which function or section git says they are in.
The diff is always dark, in an editor's high-contrast palette: changed lines get a faint tint (stronger in the line-number
gutter) so the syntax colors carry the code. The file tree follows the theme. Lantern's own themes keep that palette; the other dark themes (Solarized Dark, Nord,
Dracula) lend the diff their own background and syntax colors.

In split view the divider stays where you put it (half the width by default) in every file, and the file itself never
scrolls sideways. Each half scrolls on its own: its code slides under its line numbers and +/- signs, which stay put.
Each file has a scrollbar under each half, pinned to the bottom of the pane while the file is on screen and as long as
that half's longest line (`D.sideWidths`, tabs at 4). A sideways swipe or shift+wheel scrolls the half under the
pointer. Vertical scrolling is shared, so the two sides stay row-aligned. Where each file's halves were scrolled to
survives a live refresh, folding and unfolding. With **Wrap long lines** on, nothing scrolls sideways and the scrollbars go.

The editor used is the `editor` setting (a shell template with `{path}` and `{line}`), else VS Code's `code` CLI, else
the default app for the file. Only files inside the reviewed repo can be opened.

## Comments and threads

A comment records:
- the view it was left in (`all`, `committed` or `pushed`);
- the file and line;
- the side: `new` for added and context lines, `old` for removed ones;
- an optional start line, for a range;
- the code it was written on (capped).

It is shown under its last line, in any view, while that line still reads the same. A comment on a committed line shows
in All code and Committed alike. If the line has changed since, the comment moves to a block at the top of the view it
was left in, quoting the code it was on. Comments saved by older versions (keyed by a commit sha, `ALL` or `WIP`) count as
Committed or All code.

The loop with Claude:

1. You comment and press **Done**.
2. Claude runs `lantern review-comments --wait N` (or the MCP tool with `wait_seconds`). It gets each open comment's id,
   view, `file:line`, code, text and replies, and then the resolved ones in brief.
3. Claude fixes the code (the diff updates live) and answers with `lantern review-reply <id> "…" [--resolve]`. The
   reply appears in the thread. A reply from Claude starts a new round: Done is cleared, so the next `--wait` blocks
   until you press Done again.
4. You reply, resolve or reopen, and press Done again.

State is saved per repo in the data folder (`<hash>.review.json`). When the app and the web view both change a review
at once, the web view owns the comment list, text, resolved flags, viewed marks and Done. Replies are merged by id, so
neither side loses one (`ReviewState.merge` in `Sources/Shared/Models.swift`).

## Read-only git

Every git call goes through `Git.run` (`Sources/App/Git.swift`): `/usr/bin/git` with `GIT_OPTIONAL_LOCKS=0`, so
`status` never takes the index lock while you or Claude commit, plus `GIT_TERMINAL_PROMPT=0` and no stdin. Output past
`Git.maxOutputBytes` is dropped and the pane says the diff was cut off. Only read commands are used: `rev-parse`,
`rev-list`, `merge-base`, `symbolic-ref`, `diff`, `status`, `ls-files` and `for-each-ref`.

## Where it lives in code

- `Sources/App/Git.swift`: choosing the base and the pushed branch, the refresh fingerprint, the diff for each view.
- `Sources/App/Controller+Review.swift`: review tabs, live refresh, saving state, Claude's replies, opening files.
- `Sources/Shared/Models.swift`: `ReviewScope` (the view names the CLI, MCP and web share), comments and review state.
- `Resources/web/diff.js`: patch parsing, the file tree, split-view pairing, word diff, hidden-line counts, file keys,
  comment matching (unit-tested).
- `Resources/web/review.js`: the UI. Its colors are the `#rv` variables at the end of `Resources/web/style.css`.
- `Sources/CLI/Format.swift`: the text Claude reads back.
