#!/bin/bash
# Records docs/demo.gif: a scripted run of Claude driving Lantern + a human commenting. Fake data, sandboxed
# (isolated LANTERN_HOME, off-screen test mode). Needs ffmpeg. Frames come from WKWebView snapshots.
set -uo pipefail
cd "$(dirname "$0")/.."; ROOT="$PWD"
export LANTERN_HOME="$(mktemp -d /tmp/lt.XXXX)" LANTERN_TEST=1
APP="$ROOT/build/Build/Products/Debug/Lantern.app"; export LANTERN_APP="$APP"
L="$ROOT/build/Build/Products/Debug/lantern"
W="$(mktemp -d /tmp/ltd.XXXX)"; cp docs/demo/*.md "$W/"
F="$(mktemp -d /tmp/ltf.XXXX)"; : > "$F/list.txt"; N=0
trap '"$L" close >/dev/null 2>&1; pkill -f "$APP/Contents/MacOS/Lantern" 2>/dev/null; rm -rf "$LANTERN_HOME" "$W"' EXIT

ev(){ "$L" eval "$1" >/dev/null 2>&1; }
# frame <seconds to show it>
frame(){ N=$((N+1)); local f; f=$(printf "%s/f%03d.png" "$F" "$N"); "$L" snapshot "$f" >/dev/null 2>&1; printf "file '%s'\nduration %s\n" "$f" "$1" >> "$F/list.txt"; }
cap(){ ev "(()=>{let c=document.getElementById('democap');if(!c){c=document.createElement('div');c.id='democap';c.style.cssText='position:fixed;left:50%;bottom:22px;transform:translateX(-50%);z-index:300;background:#2d3748;color:#fff;font:600 14px ui-monospace,Menlo,monospace;padding:9px 18px;border-radius:999px;box-shadow:0 6px 24px rgba(0,0,0,.3);white-space:nowrap';document.body.append(c)}c.innerHTML='$1'})()"; sleep 0.25; }
claude(){ cap "<span style=\\\"color:#ff8657\\\">Claude</span> &rsaquo; $1"; }
human(){ cap "<span style=\\\"color:#7fe0c4\\\">You</span> &rsaquo; $1"; }
select_text(){ ev "(()=>{const p=[...document.querySelectorAll('#docin .blk p, #docin .blk li, #docin .blk td')].find(p=>p.textContent.includes('$1'));const w=document.createTreeWalker(p,NodeFilter.SHOW_TEXT);let n;while(n=w.nextNode()){const i=n.textContent.indexOf('$1');if(i>=0){const r=document.createRange();r.setStart(n,i);r.setEnd(n,i+'$1'.length);const s=getSelection();s.removeAllRanges();s.addRange(r);p.dispatchEvent(new MouseEvent('mouseup',{bubbles:true}));return 1}}})()"; sleep 0.5; }
comment(){ select_text "$1"; frame 0.9
  ev "document.getElementById('cbtn').click()"; sleep 0.3
  ev "(()=>{const t=document.querySelector('#cpop textarea');t.value='$2'})()"; sleep 0.2; frame 1.6
  ev "[...document.querySelectorAll('#cpop .ask-send')][0].click()"; sleep 0.6; frame 1.0; }

"$L" open "$W" >/dev/null; for i in 1 2 3 4 5 6 7 8; do sleep 1; "$L" list >/dev/null 2>&1 && break; done; sleep 3
"$L" window --width 1100 --height 720 >/dev/null 2>&1; sleep 1
"$L" switch migration-plan >/dev/null 2>&1; sleep 1.5

# 1. Claude opens the plan
claude "lantern_open  migration-plan.md"; frame 2.2
# 2. Claude points at a section
claude "lantern_goto  \\\"Rollout\\\""; "$L" goto "Rollout" >/dev/null 2>&1
for i in 1 2 3; do sleep 0.3; frame 0.35; done; sleep 0.6; frame 1.4
# 3. Claude edits the file, changes glow live
claude "edits the plan  (risk now High, new task)"
perl -pi -e 's/\| Backfill 14M invoices \| Medium \|/| Backfill 14M invoices | High |/; $_ .= "- [ ] Rollback drill with on-call\n" if /Sign-off from Finance/' "$W/migration-plan.md"
for i in 1 2 3; do sleep 0.4; frame 0.4; done; sleep 0.5; frame 1.6
# 4. You highlight + comment
human "highlight text, leave a comment"; ev "document.getElementById('doc').scrollTop=0"; sleep 0.6; frame 0.8
comment "append-only event log" "Can we snapshot every 10k events so replays stay fast?"
ev "document.getElementById('doc').scrollTop=520"; sleep 0.5
comment "Backfill 14M invoices" "Run this off-peak. Last time it locked the table."
# 5. Sidebar
human "open the comments sidebar  (cmd+shift+C)"
ev "document.dispatchEvent(new KeyboardEvent('keydown',{code:'KeyC',key:'c',metaKey:true,shiftKey:true,bubbles:true}))"; sleep 0.8; frame 1.8
ev "document.querySelectorAll('#csb .crow')[0].click()"; sleep 1.0; frame 1.8
# 6. Send to Claude, Claude reads them
human "press Done"; ev "document.querySelector('#csb .ask-send').click()"; sleep 0.6; frame 1.4
claude "lantern_comments  &rarr; reads your 2 comments"; frame 2.6

printf "file '%s'\n" "$(tail -2 "$F/list.txt" | head -1 | sed "s/file '\(.*\)'/\1/")" >> "$F/list.txt"
ffmpeg -y -loglevel error -f concat -safe 0 -i "$F/list.txt" \
  -vf "fps=10,scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
  "$ROOT/docs/demo.gif" && ls -la "$ROOT/docs/demo.gif"; rm -rf "$F"
