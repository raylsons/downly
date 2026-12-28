#!/bin/zsh
# render.sh in.svg out.png width height [scale]
in=$1; out=$2; w=$3; h=$4; s=${5:-1}
ww=$(( w < 600 ? 600 : w )); hh=$(( h < 600 ? 600 : h ))
html=/tmp/downly-icone/r_$$.html
print -r -- "<html><body style='margin:0;background:transparent'><img src='file://$in' style='display:block;width:${w}px;height:${h}px'></body></html>" > $html
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --no-first-run --no-default-browser-check --user-data-dir=/tmp/downly-icone/chrome-prof --hide-scrollbars --default-background-color=00000000 --force-device-scale-factor=$s --window-size=$ww,$hh --screenshot=$out.full.png file://$html >/dev/null 2>&1
rm -f $html
/Library/Frameworks/Python.framework/Versions/3.11/bin/python3 -c "
from PIL import Image; import sys
im=Image.open('$out.full.png'); im.crop((0,0,int($w*$s),int($h*$s))).save('$out')" && rm -f $out.full.png
