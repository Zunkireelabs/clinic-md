#!/bin/sh
# render-board.sh <module> <BoardName> <out.png>: renders one board from tools/mockups/<module>.py to a PNG (1440 wide) for side-by-side checks.
M=$1; B=$2; OUT=$3; D=$(mktemp -d); S=${SESSION:-board-render}
cd "$(dirname "$0")" && python3 -c "
import importlib; m=importlib.import_module('$M')
f=[f for n,_,f in m.BOARDS if n=='$B'][0]
open('$D/b.html','w').write('<!doctype html><meta charset=utf-8><link href=\"https://fonts.googleapis.com/css2?family=Figtree:wght@400;500;600;700&display=swap\" rel=stylesheet><body style=margin:0>'+f()+'</body>')" || exit 1
agent-browser --session $S set viewport 1440 900 >/dev/null 2>&1
agent-browser --session $S open "file://$D/b.html" >/dev/null && sleep 2 && agent-browser --session $S screenshot --full "$OUT" >/dev/null && echo "$OUT"
