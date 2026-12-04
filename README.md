# Lantern 🏮

**A lightweight markdown viewer that Claude Code can drive, and you can talk back to.** It gives the Claude terminal a taste of the Claude desktop app: rendered docs, live edits, highlights and comments, all in a small native window beside your terminal.

![Claude opens a plan, scrolls to a section, edits it live, then reads the comments you left](docs/demo.gif)

## Why

Claude Code lives in the terminal, so plans, specs and design docs show up as raw markdown. No diagrams, no tables, no way to point at a sentence and say "change this". The desktop app has that UI. The terminal doesn't. Lantern fills the gap without leaving the terminal:

- **Claude controls the viewer.** It opens docs, switches tabs, scrolls you to a section and resizes the window, all through MCP tools.
- **You watch it work live.** Edit the file and the changed blocks glow, with no re-opening or refreshing.
- **You talk back in the doc.** Highlight any text and leave a comment, or answer questions Claude put in the plan. ⌘⇧C opens every comment in a sidebar. Press **Done** and Claude reads them.
- **Settings drawer**: the ⚙︎ gear right of the zoom control (or Lantern ▸ Settings…, ⌘,) slides it in from the right, with the theme, line wrapping and the review's diff layout and whitespace option.
- **Themes**: the settings drawer (or View ▸ Theme) switches between System (Lantern Light or Dark, following macOS), Lantern Light, Lantern Dark, Sepia, Solarized Light, Solarized Dark, Nord and Dracula. The choice is remembered.
- **Long code lines scroll sideways** (shift+wheel or a trackpad swipe) in code blocks and in the review diff (in split view, each half on its own). **Wrap long lines** in the settings drawer, or View ▸ Wrap Long Lines (⌥⌘Z), wraps them instead, everywhere.
- **Nothing touches your files.** Comments and answers are stored beside the plan, never in the `.md`.
- **Renders everything**: Mermaid, tables, highlighted code, task lists, frontmatter cards, `file:line` links. Open a folder and every `.md` becomes a tab.

|  |  |
|---|---|
| ![Highlight and comment](docs/comments.png) **Highlight → comment** | ![Question box](docs/ask.png) **Claude asks, you answer** |

![Dark mode](docs/dark.png)

## Review changes

Ask Claude to open its changes in Lantern (`lantern_review`) and you get a local diff viewer laid out like your editor's, before or after pushing: the changed files as a folder tree on the left, every file's diff on the right.

- It shows the branch's most current changes. **All code** (the default) is everything since the branch left the default branch, committed or not, new files included. Switch to **Committed** or **Pushed** to see only what is committed or only what the remote has.
- Each file has its name, its **+/−** counts and a **Viewed** box that folds it away (and ticks it in the tree) until its diff changes again. `n` / `p` step through files, `v` marks the current one viewed.
- **Unified or split** diffs, the changed words marked within each changed line, and **Hide whitespace** (both in the settings drawer). In split view, drag the line between the halves to resize them; each half scrolls sideways on its own.
- The file tree can be hidden (the toolbar button or `t`) and resized by dragging its edge. Layout choices are remembered. **Open** next to a file name opens it in your editor; select code to comment on those lines.
- Click a line number to comment, or shift-click a second one to comment on a range. **Done** sends the comments; Claude reads them with `lantern_review_comments` (view, file, lines, the code), fixes what you flagged, and **replies in the thread** (`lantern_review_reply`), resolving it if it's done. You reply, resolve or reopen, and the loop goes on. The **Comments** tab lists every thread.
- It follows your edits and commits live. Comments on code that has since changed are kept at the top of the view. It never writes to git.

    lantern review [dir] [--base REF] [--scope all|committed|pushed] [--file F] [--focus]
    lantern review-comments [dir] [--wait N]
    lantern review-reply <id> [text...] [--resolve|--reopen] [--repo DIR]

How it works, and how it picks the base branch: [docs/git-review.md](docs/git-review.md).

## Install

    ./scripts/install.sh      # builds, installs /Applications/Lantern.app + ~/.local/bin/lantern, smoke-tests
    claude mcp add --scope user lantern -- ~/.local/bin/lantern mcp

Needs macOS, Xcode and `xcodegen`. Builds are ad-hoc signed by default. To sign with your own Apple Development cert (so macOS stops re-asking for folder access after every rebuild), copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your team ID.

## Use

Claude drives it through MCP tools (`lantern_open`, `lantern_switch`, `lantern_goto`, `lantern_review`, `lantern_review_comments`, `lantern_review_reply`, `lantern_answers`, `lantern_comments`, `lantern_window`, `lantern_screenshot`, `lantern_list`, `lantern_close`). Or use the CLI yourself:

    lantern open <file|dir>... [--focus]
    lantern switch <file|index|name>
    lantern goto <heading|text|answer-id>
    lantern answers [file] [--wait N]      # replies typed into question boxes
    lantern comments [file] [--wait N]     # highlight comments; Done marks them sent
    lantern window [--width N] [--height N] [--center] [--zoom in|out|reset|125%] [--theme <id>]
    lantern list | close | snapshot <out.png>

**Zoom** with the **− 100% +** control at the top right of the window (click the percentage for actual size), or
⌘= / ⌘− / ⌘0. The level is remembered.

**Settings** with the ⚙︎ gear right of the zoom control, or ⌘,. Esc or a click outside closes the drawer.

**Themes** from the settings drawer, View ▸ Theme or `lantern window --theme nord` (an id or a name: `system`, `light`, `dark`, `sepia`,
`solarized-light`, `solarized-dark`, `nord`, `dracula`).

Ask a question in a doc with a fenced block:

    ```answer q1
    Which database should we use?
    ```

## Develop

    xcodegen generate
    ./scripts/unit.sh            # unit tests, no app (node + swiftc)
    ./scripts/test.sh            # end-to-end suite, runs a hidden test instance of the app
    ./scripts/demo-shots.sh      # regenerates docs/*.png from docs/demo (fake data)
    ./scripts/demo-gif.sh        # re-records docs/demo.gif (needs ffmpeg)

Code layout, standards and how to test: [CLAUDE.md](CLAUDE.md) and [docs/](docs/).
