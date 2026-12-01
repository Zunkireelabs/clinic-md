#!/bin/zsh
# Usage: pat_measure.sh — builds patient.py tall, measures each board's content (main children + footer), writes heights.json, rebuilds, screenshots.
G=${0:A:h}; P=${MOCK_OUT:-$G/out}; SH=$P/../shots; S=cmd-mockups-pat
cd $G && MEASURE=1 python3 build.py patient >/dev/null
for f in $P/Pat*.dc.html; do
  t=$(grep -o '<title>ClinicMD [^<]*' $f | sed 's/<title>ClinicMD //'); w=$(grep -o '"width":[0-9]*' $f | cut -d: -f2)
  agent-browser --session $S open "file://$f" >/dev/null 2>&1; agent-browser --session $S set viewport $w 2400 >/dev/null 2>&1
  r=$(agent-browser --session $S eval "(()=>{const m=document.querySelector('main[data-measure]');let b=0;m.querySelectorAll(':scope > *').forEach(c=>{b=Math.max(b,c.getBoundingClientRect().bottom)});const ft=document.querySelector('footer');const fh=ft?ft.getBoundingClientRect().height:0;return Math.max(844,Math.ceil((b+24+fh)/4)*4)})()" 2>/dev/null | tail -1)
  python3 -c "import json,sys,os;h=json.load(open('heights.json')) if os.path.exists('heights.json') else {};h[sys.argv[1]]=int(sys.argv[2]);json.dump(h,open('heights.json','w'),ensure_ascii=False)" "$t" "$r"; echo "$r $t"
done
agent-browser --session $S close >/dev/null 2>&1
python3 build.py patient >/dev/null
for f in $P/Pat*.dc.html; do n=${f:t:r:r}; w=$(grep -o '"width":[0-9]*' $f | cut -d: -f2); h=$(grep -o '"height":[0-9]*' $f | cut -d: -f2)
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars --virtual-time-budget=3000 --window-size=$w,$h --screenshot=$SH/$n.png "file://$f" >/dev/null 2>&1; done
