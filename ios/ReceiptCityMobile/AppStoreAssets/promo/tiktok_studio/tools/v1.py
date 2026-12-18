from studio import *
import os; os.makedirs('out',exist_ok=True)
def blue(f):
    g=f.copy(); R=g[440:860,380:700].astype(int); m=(R[...,2]-np.maximum(R[...,0],R[...,1]//1)>18)&(R[...,2]>90); m=ndimage.binary_closing(ndimage.binary_opening(m,iterations=1),iterations=3)
    lab,n=ndimage.label(m)
    if n: sz=ndimage.sum(m,lab,range(1,n+1)); k=1+int(np.argmax(sz)); R[lab==k]=(0,255,0)
    g[440:860,380:700]=R; return g.astype(np.uint8)
T,w1,w2=14.96,19.58,21.92; d='a/'
shots=[
 (plain(d+'c1.mp4',1.55,4.25),'夜、帰ってきて、',330),
 (plain(d+'c2.mp4',1.5,4.2),'おにぎりとお茶の',330),
 (plain(d+'c3.mp4',2.9,5.5),'レシートを1枚撮ると、',330),
 (phone(d+'c4.mp4',3.6,6.6,app('t1',[(0,T-2.2,1)]),1.35),'お店も金額も自動で入って、',330),
 (phone(d+'c5.mp4',4.3,7.6,app('t1',[(0,T-.3,1),(1.4,w1-.1,1)]),1.4),'使ったお金が街になって、',330),
 (phone(d+'c6.mp4',3.6,6.0,app('t1',[(0,w2-.2,.8)]),1.0,.8,ex=1.05,pre=blue),'数字じゃなく、街で',330),
 (phone(d+'c7.mp4',6.2,9.4,app('t1',[(0,w2-.3,1)]),1.25),'静かに振り返る家計簿',250)]
amb=[(d+'c1.mp4',1.55),(d+'c2.mp4',1.5),(d+'c3.mp4',2.9),(d+'c4.mp4',3.6),(d+'c5.mp4',4.3),(d+'c6.mp4',3.6),(d+'c7.mp4',6.2)]
build('01_onigiri',shots,('lofi',84,11),amb)
