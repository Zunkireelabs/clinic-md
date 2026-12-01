#!/bin/zsh
# Usage: pmeasure.sh <module> <file-prefix>. Phone boards (390 wide): measures content height, writes heights.json, rebuilds, screenshots.
G=${0:A:h}; P=${MOCK_OUT:-$G/out}; SH=${MOCK_SHOTS:-$P/../shots}; S=cmd-mockups-lead
cd $G && MEASURE=1 python3 build.py $1 >/dev/null
python3 - "$P" "$2" > $G/list.txt <<'PY'
import sys,glob,re
for f in sorted(glob.glob(f"{sys.argv[1]}/{sys.argv[2]}*.dc.html")):
    t=re.search(r'<title>ClinicMD ([^<]*)',open(f).read()).group(1); print(f"{f}\t{t}")
PY
python3 -c "import json,os;print(json.dumps(json.load(open('heights.json')) if os.path.exists('heights.json') else {}))" > $G/h.json
while IFS=$'\t' read f t; do
  agent-browser --session $S open "file://$f" >/dev/null 2>&1
  agent-browser --session $S set viewport 390 4000 >/dev/null 2>&1
  r=$(agent-browser --session $S eval "(()=>{const m=document.querySelector('main[data-measure]');let b=0;m.querySelectorAll(':scope > *').forEach(c=>{b=Math.max(b,c.getBoundingClientRect().bottom)});const nav=document.querySelector('nav[aria-label=\"Main\"]').getBoundingClientRect().height;return Math.max(844,Math.ceil((b+24+nav)/4)*4)})()" 2>/dev/null | tail -1)
  python3 -c "import json,sys;h=json.load(open('$G/h.json'));h[sys.argv[1]]=int(sys.argv[2]);json.dump(h,open('$G/h.json','w'),ensure_ascii=False)" "$t" "$r"
  echo "$r  $t"
done < $G/list.txt
agent-browser --session $S close >/dev/null 2>&1
mv $G/h.json $G/heights.json
python3 build.py $1 >/dev/null
mkdir -p $SH
while IFS=$'\t' read f t; do n=${f:t:r:r}; h=$(grep -o '"height":[0-9]*' $f | cut -d: -f2)
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars --virtual-time-budget=3000 --window-size=390,$h --screenshot=$SH/$n.png "file://$f" >/dev/null 2>&1
done < $G/list.txt
