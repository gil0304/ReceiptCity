import sys
W,H=1320,2868
N=5
# App Store leaves a gap between screenshots; shift phones that cross it so the edges line up.
GAP=98
PANEL=int(sys.argv[2]) if len(sys.argv)>2 else 0
def across(cx,home):
    """Shift a phone belonging to panel 'home' when drawing its neighbour."""
    return cx-(PANEL-home)*GAP if PANEL in (2,3) else cx
def phone(src,cx,cy,rot,sw=940,z=1):
    sh=round(sw*2868/1320); b=30
    w,h=sw+2*b,sh+2*b
    return f'''<div class="phone" style="left:{cx-w/2}px;top:{cy-h/2}px;width:{w}px;height:{h}px;transform:rotate({rot}deg);z-index:{z}">
<img src="{src}" style="width:{sw}px;height:{sh}px"></div>'''
def cap(x,y,lines,align='left',size=96):
    return f'<div class="cap" style="left:{x}px;top:{y}px;text-align:{align};font-size:{size}px">'+'<br>'.join(lines)+'</div>'
els=[]
# Panel 1: title
els.append(f'''<div class="hero" style="left:0;width:{W}px">
<div class="brand"><img src="icon.png"><span>Receipt City</span></div>
<div class="sub">〜 レシートで育つ3Dの街 〜</div>
<div class="copy">レシートを撮るだけで<br>使ったお金が街になる。<br>毎月の支出を<br>やさしく振り返ろう。</div></div>''')
# Panels 2-3
els.append(cap(W+110,230,['撮るだけで','街が育つ']))
els.append(phone('day.png',across(W*1.86,2),H*0.60,16,z=1))
els.append(phone('evening.png',across(W*2.43,3),H*0.72,16,sw=840,z=2))
els.append(f'<div class="badge" style="right:{W*2+380}px;top:98px">Premium</div>')
els.append(cap(W*2+330,230,['時間も季節も','移ろう街'],align='right'))
# Panels 4-5
els.append(cap(W*3+110,230,['支出が','ひと目でわかる']))
els.append(phone('records.png',W*3.5,H*0.64,-12,sw=900,z=1))
els.append(phone('customize.png',W*4.5,H*0.66,10,sw=880,z=2))
els.append(cap(W*4+260,230,['Premiumで','自分だけの街に'],align='right'))
html=f'''<!doctype html><html><head><meta charset="utf-8"><style>
html,body{{margin:0;width:{W*N}px;height:{H}px;overflow:hidden}}
body{{position:relative;font-family:"Hiragino Maru Gothic ProN","Hiragino Sans",sans-serif;color:#1d4a45;
background:
 radial-gradient(1400px 1100px at {W*0.15}px {H*1.02}px, rgba(242,160,123,.55), transparent 70%),
 radial-gradient(1600px 1200px at {W*1.4}px {H*0.95}px, rgba(246,203,106,.45), transparent 70%),
 radial-gradient(1500px 1200px at {W*2.6}px {H*1.05}px, rgba(242,160,123,.45), transparent 70%),
 radial-gradient(1500px 1200px at {W*3.7}px {H*0.98}px, rgba(246,203,106,.42), transparent 70%),
 radial-gradient(1500px 1200px at {W*4.8}px {H*1.02}px, rgba(242,160,123,.5), transparent 70%),
 radial-gradient(1800px 900px at {W*2.5}px -200px, rgba(255,255,255,.9), transparent 70%),
 linear-gradient(180deg,#f4f8f1 0%,#e2f2ec 38%,#9fd3c4 72%,#4fa595 100%);}}
.phone{{position:absolute;box-sizing:border-box;padding:30px;border-radius:168px;background:#141616;
 box-shadow:0 0 0 7px #3b4241, 0 0 0 9px #1a1d1d, 0 90px 120px rgba(18,62,56,.38);}}
.phone img{{display:block;border-radius:138px}}
.cap{{position:absolute;font-weight:700;line-height:1.45;letter-spacing:.08em;z-index:5}}
.badge{{position:absolute;z-index:5;height:108px;padding:0 48px;border-radius:999px;background:#2e8073;color:#fff;font:700 62px/106px ui-rounded,"SF Pro Rounded",sans-serif;letter-spacing:.03em}}
.hero{{position:absolute;top:0;height:{H}px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:0}}
.brand{{display:flex;align-items:center;gap:44px;margin-top:-180px}}
.brand img{{width:250px;height:250px;border-radius:56px;box-shadow:0 26px 50px rgba(18,62,56,.28)}}
.brand span{{font-family:ui-rounded,"SF Pro Rounded",sans-serif;font-weight:700;font-size:128px;letter-spacing:.02em}}
.sub{{margin-top:70px;font-size:66px;font-weight:700;letter-spacing:.14em}}
.copy{{margin-top:200px;font-size:76px;line-height:2.15;letter-spacing:.16em;text-align:center;font-weight:700}}
</style></head><body>{''.join(els)}</body></html>'''
open(sys.argv[1],'w').write(html)
