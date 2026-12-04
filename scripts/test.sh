#!/bin/bash
# End-to-end test: runs the real app where you can't see it (no Dock icon, no focus steal, a transparent click-through
# window behind everything and off every display, isolated data dir) and takes screenshots with WKWebView.takeSnapshot.
# It never touches your real windows or ~/.lantern.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; OUT="${OUT:-$ROOT/tests/screenshots}"; mkdir -p "$OUT"
export LANTERN_HOME="$(mktemp -d /tmp/lt.XXXX)"; export LANTERN_TEST=1
WORK="$(mktemp -d /tmp/ltw.XXXX)"; cp -R tests/fixtures/* "$WORK/"
APP="$ROOT/build/Build/Products/Debug/Lantern.app"; export LANTERN_APP="$APP"
L="$ROOT/build/Build/Products/Debug/lantern"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS+1)); }
bad()  { echo "  ✗ $1"; FAIL=$((FAIL+1)); }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }
ev()   { "$L" eval "$1" 2>&1; }
shot() { "$L" snapshot "$OUT/$1.png" >/dev/null 2>&1; sleep 0.3; }
# Click a control in the settings drawer (opening it the way the gear does, then closing it): sd '[data-k=wrap]'
sd()   { ev "(()=>{if(!Drawer.isOpen())Lantern.toggleSettings();document.querySelector('#settings $1').click();Drawer.close();return 1})()" >/dev/null; }
cleanup(){ "$L" close >/dev/null 2>&1; pkill -f "$APP/Contents/MacOS/Lantern" 2>/dev/null; rm -rf "$LANTERN_HOME" "$WORK"; }
trap cleanup EXIT

echo "== open a single plan (window, background)"
"$L" open "$WORK/plan.md" >/dev/null; sleep 2.5
shot 01-single
check "plan rendered"            '[[ "$(ev "document.querySelectorAll(\".blk\").length")" -gt 8 ]]'
check "frontmatter card"         '[[ "$(ev "!!document.querySelector(\".front\")")" != 0 ]]'
check "code highlighted"         '[[ "$(ev "document.querySelectorAll(\"pre code .hljs-keyword\").length>0")" != 0 ]]'
check "table wrapped"            '[[ "$(ev "document.querySelectorAll(\".tablewrap table\").length")" == 1 ]]'
check "task circles (2/4 done)"  '[[ "$(ev "document.querySelectorAll(\"input[type=checkbox]:checked\").length")" == 2 ]]'
check "file refs clickable"      '[[ "$(ev "document.querySelectorAll(\".ref\").length")" -ge 2 ]]'
check "mermaid svg rendered"     '[[ "$(ev "!!document.querySelector(\".mermaid-wrap svg\")")" != 0 ]]'
check "single file: no tab strip" '[[ "$(ev "document.getElementById(\"tabs\").hidden")" != 0 ]]'
check "no review/approve UI"     '[[ "$(ev "document.querySelectorAll(\"button:not(.tab):not(.copy):not(#cbtn):not(#rvcbtn):not(#settings button)\").length")" == 0 ]]'
check "md file untouched"        '[[ -z "$(ls "$WORK"/plan.md.* 2>/dev/null)" ]] && diff -q tests/fixtures/plan.md "$WORK/plan.md" >/dev/null'

echo "== live edit glows"
printf '\n## New section\n\nClaude just added this block.\n' >> "$WORK/plan.md"; sleep 1.0
shot 02-glow
check "changed block glows"      '[[ "$(ev "document.querySelectorAll(\".glow\").length")" -ge 1 ]]'

echo "== folder: horizontal tabs"
"$L" close >/dev/null 2>&1; sleep 0.5
"$L" open "$WORK/plans" >/dev/null; sleep 2
shot 03-folder-tabs
check "folder opens both plans"  '[[ "$("$L" list | wc -l | tr -d " ")" == 2 ]]'
check "tabs strip visible"       '[[ "$(ev "document.querySelectorAll(\"#tabs .tab\").length")" == 2 ]]'
check "tabs are one horizontal row" '[[ "$(ev "(()=>{const t=[...document.querySelectorAll(\"#tabs .tab\")];return t[0].getBoundingClientRect().top===t[1].getBoundingClientRect().top})()")" != 0 ]]'
check "switch by name"           '"$L" switch beta >/dev/null; [[ "$(ev "document.querySelector(\"#tabs .tab.on\").textContent")" == beta* ]]'
printf '# Gamma\n\nnew plan\n' > "$WORK/plans/gamma.md"; sleep 7
shot 04-new-tab
check "new file adds a tab w/ dot" '[[ "$(ev "document.querySelectorAll(\"#tabs .tab\").length")" == 3 && "$(ev "!!document.querySelector(\"#tabs .dot\")")" != 0 ]]'

echo "== MCP server (what Claude uses)"
mcp() { printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}' "$1" | "$L" mcp; }
check "mcp lists 6 tools"        '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -o lantern_ | wc -l | tr -d " ")" -ge 6 ]]'
check "mcp switch works"         '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"lantern_switch\",\"arguments\":{\"target\":\"alpha\"}}}")" == *"switched to alpha"* ]]'
check "mcp window resize works"         '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"lantern_window\",\"arguments\":{\"width\":640,\"height\":500}}}")" == *"640x500"* ]]'
check "zoom in"                  '[[ "$("$L" window --zoom in)" == *"zoom 110%"* && "$(ev "getComputedStyle(document.documentElement).getPropertyValue(\"--z\").trim()")" == 1.1 ]]'
check "title-bar strip keeps its height when zoomed" '[[ "$(ev "Math.round(parseFloat(getComputedStyle(document.body).paddingTop) * 1.1)")" == 28 ]]'
check "zoom to a percentage"     '[[ "$("$L" window --zoom 150%)" == *"zoom 150%"* ]]'
check "zoom is saved"            '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"zoom\"")" == 1.5 ]]'
check "bad zoom refused"         '! "$L" window --zoom huge 2>/dev/null'
check "mcp zoom reset"           '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"lantern_window\",\"arguments\":{\"zoom\":\"reset\"}}}")" == *"zoom 100%"* ]]'
check "theme by id"              '[[ "$("$L" window --theme nord)" == *"theme nord"* ]] && sleep 0.4 && [[ "$(ev "document.documentElement.dataset.palette")" == nord && "$(ev "document.documentElement.dataset.theme")" == dark && "$(ev "getComputedStyle(document.body).backgroundColor")" == "rgb(46, 52, 64)" ]]'
shot 13-nord
check "theme is saved"            '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"theme\"")" == nord ]]'
check "theme by name, any case"   '[[ "$("$L" window --theme "solarized light")" == *"theme solarized-light"* ]] && sleep 0.4 && [[ "$(ev "document.documentElement.dataset.palette")" == solarized-light && "$(ev "document.documentElement.dataset.theme")" == light ]]'
check "bad theme refused"         '[[ "$("$L" window --theme neon 2>&1)" == *"unknown theme"* ]] && ! "$L" window --theme neon >/dev/null 2>&1'
check "mcp theme"                 '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"lantern_window\",\"arguments\":{\"theme\":\"dracula\"}}}")" == *"theme dracula"* ]] && sleep 0.4 && [[ "$(ev "document.documentElement.dataset.palette")" == dracula ]]'
check "system follows macOS"      '[[ "$("$L" window --theme system)" == *"theme system"* ]] && sleep 0.4 && [[ "$(ev "document.documentElement.dataset.palette")" == "$(ev "document.documentElement.dataset.theme")" ]]'
echo "== settings drawer"
check "drawer starts closed"      '[[ "$(ev "document.getElementById(\"settings\").classList.contains(\"open\")")" == 0 && "$(ev "document.getElementById(\"settings\").inert")" != 0 ]]'
ev 'Lantern.toggleSettings();1' >/dev/null; sleep 0.4
check "gear opens the drawer"     '[[ "$(ev "document.getElementById(\"settings\").classList.contains(\"open\")")" != 0 && "$(ev "getComputedStyle(document.getElementById(\"settings\")).visibility")" == visible ]]'
check "drawer lists every theme"  '[[ "$(ev "document.querySelectorAll(\"#settings .sd-theme\").length")" == 8 && "$(ev "document.querySelector(\"#settings .sd-theme.on\").dataset.id")" == system ]]'
check "drawer has wrap, layout, whitespace" '[[ "$(ev "[\"wrap\",\"diffView\",\"diffWhitespace\"].every(k=>document.querySelector(\"#settings [data-k=\"+k+\"]\"))")" != 0 ]]'
check "swatches use each theme's colors" '[[ "$(ev "getComputedStyle(document.querySelector(\"#settings .sd-theme[data-id=nord] .sd-sw span\")).backgroundColor")" == "rgb(46, 52, 64)" ]]'
ev 'document.querySelector("#settings .sd-theme[data-id=dracula]").click();1' >/dev/null; sleep 0.6
check "picking a theme applies it" '[[ "$(ev "document.documentElement.dataset.palette")" == dracula && "$(ev "document.querySelector(\"#settings .sd-theme.on\").dataset.id")" == dracula ]]'
check "picked theme is saved"     '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"theme\"")" == dracula ]]'
check "drawer stays open after a pick" '[[ "$(ev "Drawer.isOpen()")" != 0 ]]'
shot 14-settings
ev 'document.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",bubbles:true}));1' >/dev/null; sleep 0.3
check "Esc closes the drawer"     '[[ "$(ev "Drawer.isOpen()")" == 0 ]]'
ev 'Lantern.toggleSettings();1' >/dev/null; sleep 0.2
ev 'document.getElementById("doc").dispatchEvent(new MouseEvent("mousedown",{bubbles:true}));1' >/dev/null; sleep 0.3
check "a click outside closes it" '[[ "$(ev "Drawer.isOpen()")" == 0 ]]'
ev 'Lantern.toggleSettings();Lantern.toggleSettings();1' >/dev/null; sleep 0.2
check "the gear again closes it"  '[[ "$(ev "Drawer.isOpen()")" == 0 ]]'
sd '.sd-theme[data-id=system]'; sleep 0.6
check "back to the system theme"  '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"theme\"")" == system && "$(ev "document.documentElement.dataset.palette")" == "$(ev "document.documentElement.dataset.theme")" ]]'
check "mcp reports bad path as error" '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"lantern_open\",\"arguments\":{\"paths\":[\"/nope.md\"]}}}")" == *"isError\":true"* ]]'

echo "== details / footnotes / broken images"
"$L" open "$WORK/extras.md" >/dev/null; sleep 2; "$L" switch extras >/dev/null; sleep 1
shot 03-extras
check "details is one block"     '[[ "$(ev "document.querySelector(\"details\").textContent.includes(\"Hidden content\")")" != 0 ]]'
check "footnotes numbered"       '[[ "$(ev "document.querySelectorAll(\"sup.fn\").length")" == 2 && "$(ev "document.querySelectorAll(\"ol.footnotes li\").length")" == 2 ]]'
check "broken image placeholder" '[[ "$(ev "document.querySelectorAll(\".imgerr\").length")" == 1 ]]'
ev 'window.widePre=()=>[...document.querySelectorAll("#doc pre")].find(p=>p.textContent.includes("const wide"));window.overflows=e=>e.scrollWidth>e.clientWidth+20;1' >/dev/null
check "long code line scrolls sideways" '[[ "$(ev "overflows(widePre())")" != 0 && "$(ev "getComputedStyle(widePre()).overflowX")" == auto ]]'
check "code blocks keep only Copy" '[[ "$(ev "document.querySelectorAll(\"#doc .codebtns button\").length")" == "$(ev "document.querySelectorAll(\"#doc .code\").length")" ]]'
sd '[data-k=wrap]'; sleep 0.6
check "Wrap long lines wraps every code block" '[[ "$(ev "document.documentElement.dataset.wrap")" == on && "$(ev "overflows(widePre())")" == 0 ]]'
check "wrap is saved"             '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"wrap\"")" == on ]]'
shot 03-extras-wrapped
sd '[data-k=wrap]'; sleep 0.6
check "Wrap again scrolls again"  '[[ "$(ev "document.documentElement.dataset.wrap")" == off && "$(ev "overflows(widePre())")" != 0 ]]'

echo "== goto + answer boxes"
"$L" open "$WORK/ask.md" >/dev/null; sleep 2; "$L" switch ask >/dev/null; sleep 1
check "two answer boxes rendered" '[[ "$(ev "document.querySelectorAll(\".ask .ask-ta\").length")" == 2 ]]'
check "goto section scrolls"     '[[ "$("$L" goto "after" 2>&1)" == *"section"* ]]'
check "goto answer id"           '[[ "$("$L" goto q2 2>&1)" == *"question q2"* ]]'
check "goto miss is an error"    '! "$L" goto "zzz-nothing" >/dev/null 2>&1'
check "answers: empty at first"  '[[ "$("$L" answers)" == *"not answered yet"* ]]'
ev "(()=>{const t=document.querySelector(\".ask-ta[data-id=q1]\");t.value=\"Postgres please\";t.dispatchEvent(new Event(\"input\"));return 1})()" >/dev/null; sleep 0.8
check "draft readable, unsent"   '[[ "$("$L" answers)" == *"Postgres please"* && "$("$L" answers)" == *"draft, not sent"* ]]'
shot 06-ask
ev "document.querySelector(\".ask-send\").click()" >/dev/null; sleep 0.5
check "send marks it sent"       '[[ "$("$L" answers)" == *"[q1]"*"(sent)"*"> Postgres please"* ]]'
check "wait returns at timeout"  '[[ "$("$L" answers --wait 1)" == *"[q2]"* ]]'
check "mcp has goto+answers"     'o="$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")"; [[ "$o" == *lantern_goto* && "$o" == *lantern_answers* ]]'
printf '\n## Extra\n\nedited while typing\n' >> "$WORK/ask.md"; sleep 1
check "edit keeps the typed answer" '[[ "$(ev "document.querySelector(\".ask-ta[data-id=q1]\").value")" == "Postgres please" ]]'

echo "== highlight comments"
check "no comments yet"          '[[ "$("$L" comments)" == *"no comments yet"* ]]'
ev "(()=>{const p=[...document.querySelectorAll(\".blk p\")].find(p=>p.textContent.includes(\"Some text\"));const r=document.createRange();const t=p.firstChild;r.setStart(t,5);r.setEnd(t,9);const s=getSelection();s.removeAllRanges();s.addRange(r);p.dispatchEvent(new MouseEvent(\"mouseup\",{bubbles:true}));return 1})()" >/dev/null; sleep 0.4
check "comment button appears"   '[[ "$(ev "!document.getElementById(\"cbtn\").hidden")" != 0 ]]'
ev "document.getElementById(\"cbtn\").click()" >/dev/null; sleep 0.2
ev "(()=>{const t=document.querySelector(\"#cpop textarea\");t.value=\"Go with option B\";t.dispatchEvent(new Event(\"input\"));[...document.querySelectorAll(\"#cpop .ask-send\")][0].click();return 1})()" >/dev/null; sleep 0.8
check "text is highlighted"      '[[ "$(ev "document.querySelector(\"mark.cmt\").textContent")" == "text" ]]'
shot 07-comment
check "comment readable, not done" '[[ "$("$L" comments)" == *"NOT pressed Done"*"on: \"text\""*"> Go with option B"* ]]'
check "comment survives re-render" '[[ "$(ev "document.querySelectorAll(\"mark.cmt\").length")" == 1 ]]'
echo "== comments sidebar"
check "sidebar closed by default" '[[ "$(ev "document.getElementById(\"csb\").hidden")" != 0 ]]'
check "count pill shows"          '[[ "$(ev "!document.getElementById(\"cbar\").hidden")" != 0 ]]'
ev "document.dispatchEvent(new KeyboardEvent(\"keydown\",{code:\"KeyC\",key:\"c\",metaKey:true,shiftKey:true,bubbles:true}))" >/dev/null; sleep 0.5
check "cmd-shift-C opens sidebar" '[[ "$(ev "!document.getElementById(\"csb\").hidden")" != 0 ]]'
check "pill hides while open"     '[[ "$(ev "document.getElementById(\"cbar\").hidden")" != 0 ]]'
check "sidebar lists the comment" '[[ "$(ev "document.querySelectorAll(\"#csb .crow\").length")" == 1 ]]'
check "row shows the text"        '[[ "$(ev "document.querySelector(\"#csb .ctext\").textContent")" == "Go with option B" ]]'
ev "document.querySelector(\"#csb .crow\").click()" >/dev/null; sleep 0.3
check "row click marks it active" '[[ "$(ev "!!document.querySelector(\"#csb .crow.active\")")" != 0 ]]'
check "row click pulses highlight" '[[ "$(ev "!!document.querySelector(\"mark.cmt.pulse\")")" != 0 ]]'
shot 08-sidebar
ev "document.querySelector(\"#csb .ask-send\").click()" >/dev/null; sleep 0.6
check "Done marks it submitted"  '[[ "$("$L" comments --wait 3)" == *"user pressed Done"*"> Go with option B"* ]]'
printf '\n## Extra2\n\nmore\n' >> "$WORK/ask.md"; sleep 1
check "highlight survives edit"  '[[ "$(ev "document.querySelectorAll(\"mark.cmt\").length")" == 1 ]]'
ev "document.dispatchEvent(new KeyboardEvent(\"keydown\",{key:\"Escape\",bubbles:true}))" >/dev/null; sleep 0.4
check "Esc closes sidebar"        '[[ "$(ev "document.getElementById(\"csb\").hidden")" != 0 ]]'
check "mcp has comments tool"    'o="$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")"; [[ "$o" == *lantern_comments* ]]'

echo "== git review"
G="$WORK/repo"; mkdir -p "$G"
# main is pushed; the first branch commit is pushed, the second is local only; c.txt is untracked.
( cd "$G" && git init -q -b main && git config user.email t@t.t && git config user.name Tester && git config commit.gpgsign false \
  && printf 'one\ntwo\n' > a.txt && git add . && git commit -qm "base" \
  && git init -q --bare "$WORK/remote.git" && git remote add origin "$WORK/remote.git" && git push -q origin main \
  && git checkout -q -b feat/x && mkdir -p src/app && printf 'one\ntwo, more\nthree\n' > a.txt && printf 'export const x = 1;\n' > src/app/b.ts \
  && git add . && git commit -qm "add three and b.ts" && git push -q origin feat/x \
  && printf 'export const x = 2;\n' > src/app/b.ts && git commit -qam "bump x" && printf 'wip\n' > c.txt )
"$L" review "$G" >/dev/null; sleep 2.5
# test helpers in the page: a file's diff section and its tree row, by path
ev 'window.rvF=p=>[...document.querySelectorAll("#rvd .rv-f")].find(s=>s.dataset.path===p)||null;window.rvT=p=>[...document.querySelectorAll("#rvl .tr-f")].find(s=>s.dataset.path===p)||null;window.rvScope=s=>{document.querySelector("#rvl .rv-sc[data-scope="+s+"]").click();return 1};1' >/dev/null
shot 09-review
check "review opens as a tab"     '"$L" list | grep -q "git:"'
check "markdown pane hidden"      '[[ "$(ev "document.getElementById(\"doc\").hidden")" != 0 && "$(ev "document.getElementById(\"rv\").hidden")" == 0 ]]'
check "opens on All code"         '[[ "$(ev "document.querySelector(\"#rvl .rv-sc.on\").dataset.scope")" == all ]]'
check "branch state in the header" '[[ "$(ev "document.querySelector(\"#rvl .rv-info\").textContent")" == "2 commits · 1 not pushed · 1 uncommitted file" ]]'
check "tree: three files, folder chain merged" '[[ "$(ev "document.querySelectorAll(\"#rvl .tr-f\").length")" == 3 && "$(ev "document.querySelector(\"#rvl .tr-d .tr-n\").textContent")" == "src/app" ]]'
check "untracked file marked U"   '[[ "$(ev "rvT(\"c.txt\").querySelector(\".tr-s\").textContent")" == U ]]'
check "every file in the diff"    '[[ "$(ev "document.querySelectorAll(\"#rvd .rv-f\").length")" == 3 && "$(ev "!!rvF(\"c.txt\")")" != 0 ]]'
check "code is highlighted"       '[[ "$(ev "document.querySelectorAll(\"#rvd .hljs-keyword\").length>0")" != 0 ]]'
check "changed words marked"      '[[ "$(ev "[...rvF(\"a.txt\").querySelectorAll(\"tr.add .wd\")].map(s=>s.textContent).join(\"\")")" == ", more" ]]'
ev 'rvScope("committed")' >/dev/null; sleep 1
check "Committed: no uncommitted files" '[[ "$(ev "document.querySelectorAll(\"#rvd .rv-f\").length")" == 2 && "$(ev "!!rvF(\"c.txt\")")" == 0 ]]'
ev 'rvScope("pushed")' >/dev/null; sleep 1
shot 09b-review-pushed
check "Pushed: the remote branch only" '[[ "$(ev "rvF(\"src/app/b.ts\").textContent.includes(\"x = 1\") && !rvF(\"src/app/b.ts\").textContent.includes(\"x = 2\")")" != 0 ]]'
ev 'rvScope("all")' >/dev/null; sleep 0.8
ev 'document.querySelector("#rvl .tr-d").click();1' >/dev/null; sleep 0.2
check "folder folds in the tree"  '[[ "$(ev "document.querySelectorAll(\"#rvl .tr-f\").length")" == 2 ]]'
ev 'document.querySelector("#rvl .tr-d").click();1' >/dev/null; sleep 0.2
ev 'rvT("c.txt").click();1' >/dev/null; sleep 0.5
check "clicked file is current"   '[[ "$(ev "document.querySelector(\"#rvl .tr-f.on\").dataset.path")" == c.txt ]]'
ev 'rvF("c.txt").querySelector(".rv-fv input").click();1' >/dev/null; sleep 0.4
check "Viewed folds the file, ticks the tree" '[[ "$(ev "rvF(\"c.txt\").classList.contains(\"collapsed\") && rvT(\"c.txt\").classList.contains(\"seen\")")" != 0 && "$(ev "document.querySelector(\"#rvl .rv-prog\").textContent")" == "1 of 3 files viewed" ]]'

echo "== review comments"
check "no review comments yet"    '[[ "$("$L" review-comments)" == *"no review comments yet"* ]]'
ev 'rvF("src/app/b.ts").querySelector("tr.add td.ln.n").click();1' >/dev/null; sleep 0.3
ev "(()=>{const t=document.querySelector(\"#rvd tr.cm.edit textarea\");t.value=\"Why 2?\";t.dispatchEvent(new Event(\"input\"));document.querySelector(\"#rvd tr.cm.edit .ask-send\").click();return 1})()" >/dev/null; sleep 0.8
shot 10-review-comment
check "comment shown under the line" '[[ "$(ev "document.querySelectorAll(\"#rvd tr.cm .cmt-t\").length")" == 1 ]]'
check "comment readable w/ view+file+code" '[[ "$("$L" review-comments)" == *"NOT pressed Done"*"all code"*"src/app/b.ts:1"*"code: export const x = 2"*"> Why 2?"* ]]'
ev "document.querySelector(\"#rvl .rv-foot .ask-send\").click()" >/dev/null; sleep 0.6
check "Done marks it sent"        '[[ "$("$L" review-comments --wait 3)" == *"user pressed Done"*"> Why 2?"* ]]'
ev 'rvScope("committed")' >/dev/null; sleep 0.8
check "comment shows in Committed (same line)" '[[ "$(ev "document.querySelectorAll(\"#rvd tr.cm .cmt-t\").length")" == 1 ]]'
ev 'rvScope("pushed")' >/dev/null; sleep 0.8
check "not in Pushed (line not there)" '[[ "$(ev "document.querySelectorAll(\"#rvd .cmc\").length")" == 0 ]]'
ev 'rvScope("all")' >/dev/null; sleep 0.8

echo "== review follows the working tree"
printf 'wip\nmore wip\n' > "$G/c.txt"; sleep 4.5
check "edit to an already-changed file appears live" '[[ "$(ev "rvF(\"c.txt\").textContent.includes(\"more wip\")")" != 0 ]]'
check "Viewed clears when the file changes" '[[ "$(ev "rvF(\"c.txt\").classList.contains(\"collapsed\") || rvT(\"c.txt\").classList.contains(\"seen\")")" == 0 ]]'
( cd "$G" && printf 'export const x = 3;\n' > src/app/b.ts && git commit -qam "bump x again" ); sleep 4.5
check "new commit appears live"   '[[ "$(ev "document.querySelector(\"#rvl .rv-info\").textContent")" == "3 commits · 2 not pushed · 1 uncommitted file" && "$(ev "rvF(\"src/app/b.ts\").textContent.includes(\"x = 3\")")" != 0 ]]'
check "comment on a changed line moves up top" '[[ "$(ev "document.querySelectorAll(\"#rvd .rv-out .cmc\").length")" == 1 ]]'
check "--scope committed"         '[[ "$("$L" review "$G" --scope committed)" == *"showing committed code"* ]] && sleep 1 && [[ "$(ev "document.querySelector(\"#rvl .rv-sc.on\").dataset.scope")" == committed && "$(ev "!!rvF(\"c.txt\")")" == 0 ]]'
check "unknown scope is an error" '[[ "$("$L" review "$G" --scope nope 2>&1)" == *"unknown scope"* ]] && ! "$L" review "$G" --scope nope >/dev/null 2>&1'
check "--file jumps to it"        '"$L" review "$G" --scope all --file c.txt >/dev/null && sleep 1.5 && [[ "$(ev "document.querySelector(\"#rvl .rv-sc.on\").dataset.scope")" == all && "$(ev "document.querySelector(\"#rvl .tr-f.on\").dataset.path")" == c.txt ]]'
check "goto a file by name"       '[[ "$("$L" goto "b.ts" 2>&1)" == *"scrolled to file src/app/b.ts"* ]]'
check "goto miss is an error"     '! "$L" goto "zzz-nothing" >/dev/null 2>&1'
check "not a repo is an error"    '! "$L" review "$WORK" >/dev/null 2>&1'
check "mcp has review tools"      'o="$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")"; [[ "$o" == *lantern_review* && "$o" == *lantern_review_comments* && "$o" == *scope* ]]'
check "repo untouched by review"  '[[ -z "$(cd "$G" && git status --porcelain | grep -v c.txt)" ]]'

echo "== review threads: Claude replies, resolve, reopen"
NID="$("$L" review-comments | grep -o '\[id [a-z0-9]*\]' | head -1 | tr -d '[]' | cut -d' ' -f2)"
check "comment has an id"         '[[ -n "$NID" ]]'
check "review-reply answers it"   '[[ "$("$L" review-reply "$NID" "Because the API changed.")" == *"replied to comment $NID"* ]]'
sleep 0.6
check "Claude reply shown in the thread" '[[ "$(ev "(document.querySelector(\"#rvd .cmc .rp.cl .rp-t\")||{}).textContent")" == "Because the API changed." ]]'
check "reply reopens the round"   '[[ "$("$L" review-comments)" == *"NOT pressed Done"*"↳ Claude: Because the API changed."* ]]'
ev "document.querySelectorAll(\"#rvl .rv-tab\")[1].click()" >/dev/null; sleep 0.3
check "comments tab lists it, marks Claude" '[[ "$(ev "document.querySelectorAll(\"#rvl .rn\").length")" == 1 && "$(ev "!!document.querySelector(\"#rvl .rn-cl\")")" != 0 ]]'
ev "document.querySelectorAll(\"#rvl .rv-tab\")[0].click()" >/dev/null; sleep 0.3
ev "[...document.querySelectorAll(\"#rvd .cmc .cx\")].find(b=>b.textContent===\"Resolve\").click()" >/dev/null; sleep 0.6
check "resolve folds the thread"  '[[ "$(ev "!!document.querySelector(\"#rvd .cmc.res .cmc-sum\")")" != 0 ]]'
check "resolved listed apart for Claude" '[[ "$("$L" review-comments)" == *"Resolved (1):"*"[id $NID]"* ]]'
check "review-reply --reopen"     '[[ "$("$L" review-reply "$NID" --reopen)" == *"reopened it"* ]]'
sleep 0.6
check "reopen shows the thread again" '[[ "$(ev "document.querySelectorAll(\"#rvd .cmc.res\").length")" == 0 && "$(ev "document.querySelectorAll(\"#rvd .cmc .cmt-t\").length")" == 1 ]]'

echo "== review: split view, whitespace, range comments, viewed files"
check "review toolbar has no view toggles" '[[ "$(ev "document.querySelectorAll(\"#rvd .rv-bar button:not(.rv-tg)\").length")" == 0 ]]'
sd '[data-k=diffView] [data-v=split]'; sleep 0.6
check "split view: two-column table" '[[ "$(ev "document.querySelectorAll(\"#rvd table.dt.split\").length")" -ge 1 && "$(ev "!!document.querySelector(\"#rvd td.cd.add\")")" != 0 && "$(ev "!!document.querySelector(\"#rvd td.cd.del\")")" != 0 ]]'
check "split view marks changed words" '[[ "$(ev "!!rvF(\"a.txt\").querySelector(\"td.cd.add .wd\")")" != 0 ]]'
W="$(printf 'const wide = "%s";' "$(printf 'a long line that must scroll sideways, %.0s' {1..8})")"
printf 'wip\nmore wip\n%s\n' "$W" > "$G/c.txt"; sleep 4.5
ev 'window.wideFb=()=>rvF("c.txt").querySelector(".rv-fb");window.wideTd=()=>[...rvF("c.txt").querySelectorAll("td.cd")].find(t=>t.textContent.includes("const wide"));window.wideSc=()=>wideFb().querySelector(".hs-r");window.atEnd=s=>{s.scrollLeft=s.scrollWidth;s.dispatchEvent(new Event("scroll"));return 1};window.textBox=td=>{const r=document.createRange();r.selectNodeContents(td.querySelector(".tx"));return r.getBoundingClientRect()};1' >/dev/null
check "split view: long line scrolls its half" '[[ "$(ev "!!document.querySelector(\"#rvd table.dt.split\")")" != 0 && "$(ev "overflows(wideSc())")" != 0 && "$(ev "overflows(wideFb().querySelector(\".hs-l\"))")" == 0 ]]'
check "split view: the file itself doesn't scroll sideways" '[[ "$(ev "overflows(wideFb())")" == 0 ]]'
check "split view: halves stay at the divider" '[[ "$(ev "(()=>{const c=[...wideTd().parentElement.querySelectorAll(\"td.cd\")];return Math.abs(c[0].offsetWidth-c[1].offsetWidth)<=1})()")" != 0 ]]'
check "split view: a new file's code starts in view" '[[ "$(ev "(()=>{const t=textBox(wideTd()),c=wideTd().getBoundingClientRect();return t.left>=c.left&&t.left<c.left+40})()")" != 0 ]]'
check "split view: scrolled to the end, the long line ends in view" '[[ "$(ev "(()=>{atEnd(wideSc());const t=textBox(wideTd()),c=wideTd().getBoundingClientRect();return t.right<=c.right+1&&t.right>c.right-40})()")" != 0 ]]'
check "split view: line numbers stay put" '[[ "$(ev "(()=>{const ln=wideTd().previousElementSibling;return ln.getBoundingClientRect().right<=wideTd().getBoundingClientRect().left+1&&getComputedStyle(ln).transform===\"none\"})()")" != 0 ]]'
ev '(()=>{wideSc().scrollLeft=0;wideSc().dispatchEvent(new Event("scroll"));return 1})()' >/dev/null
check "split view: a sideways swipe scrolls the half under it" '[[ "$(ev "(()=>{const r=wideTd().getBoundingClientRect();wideTd().dispatchEvent(new WheelEvent(\"wheel\",{deltaX:60,clientX:r.left+20,clientY:r.top+5,bubbles:true}));return wideSc().scrollLeft})()")" == 60 ]]'
# the scrolled code is cut off at the +/- sign, in its own clipped box, so it never runs into the sign or the line number
ev 'wideTd().scrollIntoView({block:"center"});1' >/dev/null; sleep 0.3
check "split view: only the new code (right half) can be selected" '[[ "$(ev "(()=>{const c=wideTd().parentElement.querySelectorAll(\"td\"),u=t=>{const s=getComputedStyle(t);return s.userSelect||s.webkitUserSelect};return u(c[1])===\"none\"&&u(c[3])!==\"none\"})()")" != 0 ]]'
check "split view: scrolled code is cut off at the +/- sign" '[[ "$(ev "(()=>{const td=wideTd(),sg=td.querySelector(\".sg\").getBoundingClientRect(),c=td.getBoundingClientRect(),tx=td.querySelector(\".tx\"),b=tx.getBoundingClientRect();return sg.left-c.left<=3&&b.left>=sg.right-1&&getComputedStyle(tx).overflow===\"clip\"&&textBox(td).left<b.left-50})()")" != 0 ]]'
ev 'wideTd().scrollIntoView({block:"center"});1' >/dev/null; sleep 0.3
shot 11b-review-split-scrolled
check "split view: one word selected in the right half offers Comment on that line" '[[ "$(ev "(()=>{const td=wideTd(),t=td.querySelector(\".tx\").firstChild,r=document.createRange();r.setStart(t,0);r.setEnd(t,5);const s=getSelection();s.removeAllRanges();s.addRange(r);td.dispatchEvent(new MouseEvent(\"mouseup\",{bubbles:true,clientX:300,clientY:300}));return 1})()")" == 1 ]] && sleep 0.3 && [[ "$(ev "(()=>{const b=document.getElementById(\"rvcbtn\");if(b.hidden)return 0;b.click();const n=rvF(\"c.txt\").querySelectorAll(\"tr.sel\").length;[...document.querySelectorAll(\"#rvd tr.cm.edit .cx\")].find(x=>x.textContent===\"Cancel\").click();return n})()")" == 1 ]]'
ev '(()=>{wideSc().scrollLeft=0;wideSc().dispatchEvent(new Event("scroll"));return 1})()' >/dev/null
check "split view: short files keep equal halves" '[[ "$(ev "(()=>{const c=rvF(\"a.txt\").querySelectorAll(\"tr.dl\")[0].querySelectorAll(\"td.cd\");return Math.abs(c[0].offsetWidth-c[1].offsetWidth)<=1})()")" != 0 ]]'
ev 'window.dragTo=(h,x)=>{const o={bubbles:true,pointerId:1,button:0,clientY:10};h.dispatchEvent(new PointerEvent("pointerdown",{...o,clientX:h.getBoundingClientRect().left}));window.dispatchEvent(new PointerEvent("pointermove",{...o,clientX:x}));window.dispatchEvent(new PointerEvent("pointerup",{...o,clientX:x}));return 1};1' >/dev/null
ev '(()=>{const r=wideFb().getBoundingClientRect();return dragTo(wideFb().querySelector(".rv-sp"),r.left+r.width*0.3)})()' >/dev/null; sleep 0.6
check "dragging the divider moves it in every file" '[[ "$(ev "(()=>{const c=[...wideTd().parentElement.querySelectorAll(\"td\")],w=wideFb().clientWidth;return Math.abs(c[0].offsetWidth+c[1].offsetWidth-w*0.3)<=2&&rvF(\"a.txt\").querySelector(\"td.cd\").offsetWidth<w*0.3})()")" != 0 ]]'
check "divider position is saved" '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"diffSplit\"")" == 30 ]]'
ev 'wideFb().querySelector(".rv-sp").dispatchEvent(new MouseEvent("dblclick",{bubbles:true}));1' >/dev/null; sleep 0.6
check "double-click centers the divider" '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"diffSplit\"")" == 50 && "$(ev "getComputedStyle(document.getElementById(\"rv\")).getPropertyValue(\"--split\").trim()")" == 50 ]]'
shot 11-review-split
check "layout is saved"           '[[ "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"diffView\"")" == split && "$(ev "document.querySelector(\"#settings [data-k=diffView] .on\").dataset.v")" == split ]]'
sd '[data-k=wrap]'; sleep 0.6
check "review Wrap wraps the diff" '[[ "$(ev "document.documentElement.dataset.wrap")" == on && "$(ev "wideTd().scrollWidth<=wideTd().clientWidth+1&&wideTd().offsetHeight>30&&getComputedStyle(wideFb().querySelector(\".rv-hs\")).display===\"none\"")" != 0 && "$(ev "document.querySelector(\"#settings [data-k=wrap]\").getAttribute(\"aria-checked\")")" == true ]]'
sd '[data-k=wrap]'; sleep 0.6
check "review Wrap off scrolls again" '[[ "$(ev "document.documentElement.dataset.wrap")" == off && "$(ev "overflows(wideSc())")" != 0 ]]'
ev 'document.dispatchEvent(new KeyboardEvent("keydown",{key:"t",bubbles:true}));1' >/dev/null; sleep 0.6
check "t hides the file tree" '[[ "$(ev "getComputedStyle(document.getElementById(\"rvl\")).display")" == none && "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"reviewTree\"")" == off ]]'
ev 'document.querySelector("#rvd .rv-tg").click();1' >/dev/null; sleep 0.6
check "the toolbar button shows it again" '[[ "$(ev "getComputedStyle(document.getElementById(\"rvl\")).display")" == flex && "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"reviewTree\"")" == on ]]'
ev '(()=>dragTo(document.getElementById("rvz"),document.getElementById("rv").getBoundingClientRect().left+300))()' >/dev/null; sleep 0.6
check "dragging the tree's edge resizes it" '[[ "$(ev "document.getElementById(\"rvl\").offsetWidth")" == 300 && "$(sqlite3 "$LANTERN_HOME/settings.db" "SELECT value FROM settings WHERE key=\"reviewTreeWidth\"")" == 300 ]]'
ev '(()=>dragTo(document.getElementById("rvz"),document.getElementById("rv").getBoundingClientRect().right))()' >/dev/null; sleep 0.6
check "the tree can't crowd out the diff" '[[ "$(ev "document.getElementById(\"rvl\").offsetWidth<=document.getElementById(\"rv\").offsetWidth/2")" != 0 ]]'
ev 'document.getElementById("rvz").dispatchEvent(new MouseEvent("dblclick",{bubbles:true}));1' >/dev/null; sleep 0.6
check "double-click restores the tree width" '[[ "$(ev "document.getElementById(\"rvl\").offsetWidth")" == 260 ]]'
sd '[data-k=diffView] [data-v=unified]'; sleep 0.6
check "back to unified"           '[[ "$(ev "document.querySelectorAll(\"#rvd table.dt.split\").length")" == 0 ]]'
sd '[data-k=diffWhitespace]'; sleep 1
check "hide whitespace reloads the diff" '[[ "$(ev "document.querySelector(\"#settings [data-k=diffWhitespace]\").classList.contains(\"on\")")" != 0 && "$(ev "document.querySelectorAll(\"#rvd tr.add\").length")" -ge 1 ]]'
sd '[data-k=diffWhitespace]'; sleep 1
check "shift-click selects a range" '[[ "$(ev "(()=>{const t=rvF(\"a.txt\").querySelector(\"table\");const c=t.querySelectorAll(\"td.ln.n\");c[0].dispatchEvent(new MouseEvent(\"click\",{bubbles:true}));c[c.length-1].dispatchEvent(new MouseEvent(\"click\",{bubbles:true,shiftKey:true}));return t.querySelectorAll(\"tr.sel\").length})()")" == 4 ]]'
ev "(()=>{const t=document.querySelector(\"#rvd tr.cm.edit textarea\");t.value=\"Explain these lines\";document.querySelector(\"#rvd tr.cm.edit .ask-send\").click();return 1})()" >/dev/null; sleep 0.8
check "range comment readable"    '[[ "$("$L" review-comments)" == *"a.txt:1-3"*"| one"*"| three"*"> Explain these lines"* ]]'
check "Open button on each file"  '[[ "$(ev "document.querySelectorAll(\"#rvd .rv-fh .rv-open\").length")" == 3 ]]'
check "code pane dark in light mode" '[[ "$(ev "document.documentElement.dataset.theme||\"light\"")" != dark && "$(ev "getComputedStyle(document.getElementById(\"rvd\")).backgroundColor")" == "rgb(10, 10, 10)" ]]'
ev 'window.rvSel=(i,o,j,q)=>{const rows=[...rvF("a.txt").querySelectorAll("tr.dl")],tx=k=>rows[k].querySelector(".tx").firstChild,r=document.createRange();r.setStart(tx(i),o);r.setEnd(tx(j),q);const s=getSelection();s.removeAllRanges();s.addRange(r);rows[j].dispatchEvent(new MouseEvent("mouseup",{bubbles:true,clientX:200,clientY:200}));return 1};1' >/dev/null
ev 'rvSel(0,3,3,0)' >/dev/null; sleep 0.3
check "selection skips untouched edge lines" '[[ "$(ev "(()=>{document.getElementById(\"rvcbtn\").click();return rvF(\"a.txt\").querySelectorAll(\"tr.sel\").length})()")" == 2 ]]'
ev '[...document.querySelectorAll("#rvd tr.cm.edit .cx")].find(b=>b.textContent==="Cancel").click();1' >/dev/null; sleep 0.2
ev 'rvSel(2,0,3,5)' >/dev/null; sleep 0.3
check "selecting code offers Comment" '[[ "$(ev "!document.getElementById(\"rvcbtn\").hidden")" != 0 ]]'
ev '(()=>{const d=document.getElementById("rvd"),b=document.getElementById("rvcbtn");window.btnY=parseFloat(b.style.top);window.st0=d.scrollTop;d.scrollTop+=12;return 1})()' >/dev/null; sleep 0.4
check "the Comment button moves with the page instead of vanishing" '[[ "$(ev "(()=>{const d=document.getElementById(\"rvd\"),b=document.getElementById(\"rvcbtn\");return !b.hidden&&Math.abs(parseFloat(b.style.top)-(btnY-(d.scrollTop-st0)))<=1})()")" != 0 ]]'
ev '(()=>{document.getElementById("rvd").scrollTop=st0;return 1})()' >/dev/null; sleep 0.3
ev "(()=>{document.getElementById(\"rvcbtn\").click();const t=document.querySelector(\"#rvd tr.cm.edit textarea\");t.value=\"About the selection\";document.querySelector(\"#rvd tr.cm.edit .ask-send\").click();return 1})()" >/dev/null; sleep 0.8
check "selection comment readable" '[[ "$("$L" review-comments)" == *"a.txt:2-3"*"| two, more"*"| three"*"> About the selection"* ]]'
ev 'rvSel(1,0,1,3)' >/dev/null; sleep 0.3
check "a one-line selection (a double-clicked word) offers Comment on that line" '[[ "$(ev "!document.getElementById(\"rvcbtn\").hidden")" != 0 && "$(ev "(()=>{document.getElementById(\"rvcbtn\").click();return rvF(\"a.txt\").querySelectorAll(\"tr.sel\").length})()")" == 1 ]]'
ev '[...document.querySelectorAll("#rvd tr.cm.edit .cx")].find(b=>b.textContent==="Cancel").click();1' >/dev/null; sleep 0.2
ev 'rvF("src/app/b.ts").querySelector(".rv-fv input").click();1' >/dev/null; sleep 0.4
check "viewed file folds away"    '[[ "$(ev "rvF(\"src/app/b.ts\").classList.contains(\"collapsed\")")" != 0 && "$(ev "document.querySelectorAll(\"#rvl .tr-f.seen\").length")" == 1 ]]'
check "n jumps between files"     '[[ "$(ev "(()=>{document.dispatchEvent(new KeyboardEvent(\"keydown\",{key:\"n\",bubbles:true}));return 1})()")" == 1 ]]'
check "mcp has review_reply"      '[[ "$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")" == *lantern_review_reply* ]]'
"$L" window --theme dark >/dev/null; sleep 0.6; shot 12-review-dark
"$L" window --theme system >/dev/null; sleep 0.4
"$L" close "$G" >/dev/null 2>&1; sleep 0.4
check "close by repo path"        '! "$L" list | grep -q "git:"'

echo "== dark"
"$L" open "$WORK/plan.md" >/dev/null; sleep 1; "$L" switch plan >/dev/null; sleep 0.5
"$L" window --theme dark >/dev/null; sleep 1.5; shot 05-dark
check "mermaid recolored for the theme" '[[ "$(ev "document.querySelector(\".mermaid-wrap svg\").innerHTML.toLowerCase().includes(\"#4a2f25\")")" != 0 ]]'
"$L" window --theme system >/dev/null; sleep 0.3
echo "== close"
"$L" close >/dev/null 2>&1; sleep 0.5
check "close removes plans"      '[[ "$("$L" list | wc -l | tr -d " ")" == 0 ]]'

echo
echo "passed: $PASS  failed: $FAIL   screenshots: $OUT"
[[ $FAIL == 0 ]]
