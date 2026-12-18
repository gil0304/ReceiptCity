import sys, json, importlib; import comp; from comp import *
from PIL import ImageDraw, ImageFont
FPS=24; FP='/System/Library/Fonts/ヒラギノ角ゴシック W7.ttc'
def plain(p,a,b,z=1.0,cx=.5,cy=.5):
    n=round((b-a)*FPS); F=read(p,OW,OH,FPS,a,b-a+.1)[:n]
    if z==1: return list(F)
    w,h=OW/z,OH/z; x=min(max(cx*OW-w/2,0),OW-w); y=min(max(cy*OH-h/2,0),OH-h)
    return [np.asarray(Image.fromarray(f).resize((OW,OH),Image.LANCZOS,box=(x,y,x+w,y+h))) for f in F]
def phone(p,a,b,app,z=1.0,dim=.95,lr=(.12,.88),ts=False,ex=1.02,pre=None,ctr=.5,sp=2.4):
    n=round((b-a)*FPS); F=read(p,W,H,FPS,a,b-a+.1)[:n]
    if pre: F=np.array([pre(f) for f in F])
    comp.LR,comp.TS=lr,ts
    Q=[quad(f) for f in F]; ok=[i for i,q in enumerate(Q) if q is not None]
    Q=np.array([Q[min(ok,key=lambda j:abs(j-i))] for i in range(n)])
    med=ndimage.median_filter(Q,size=(7,1,1),mode='nearest'); Q=savgol_filter(med,min(15,n//2*2-1),2,axis=0)
    c=savgol_filter(Q.mean(1),min(41,n//2*2-1),1,axis=0); out=[]
    for i,f in enumerate(F):
        q=Q[i]; s=S*z; ox=min(max(c[i][0]*s-OW/2,0),W*s-OW); oy=min(max(c[i][1]*s-OH*ctr,0),H*s-OH)
        bg=np.asarray(Image.fromarray(f).resize((OW,OH),Image.LANCZOS,box=(ox/s,oy/s,(ox+OW)/s,(oy+OH)/s))).astype(np.float32)
        ce=q.mean(0); qq=(ce+(q-ce)*ex)*s-np.array([ox,oy]); ce=qq.mean(0)
        im=app(i/FPS); hpx=np.linalg.norm(qq[3]-qq[0]); tw=int(max(60,min(804,hpx/1748*804*1.15))); im=Image.fromarray(im).resize((tw,round(tw*1748/804)),Image.LANCZOS); aw,ah=im.size
        wa=np.asarray(im.transform((OW,OH),Image.PERSPECTIVE,tuple(coeffs(qq,[(0,0),(aw,0),(aw,ah),(0,ah)])),Image.BICUBIC)).astype(np.float32)*dim
        al=ndimage.gaussian_filter(np.clip((greenness(bg)-15)/45,0,1),.9)
        def pol(k): m=Image.new('L',(OW,OH),0); ImageDraw.Draw(m).polygon([tuple(ce+(v-ce)*k) for v in qq],fill=255); return np.asarray(m)/255.
        al*=pol(1.07); bm=pol(sp)>0; lim=np.maximum(bg[...,0],bg[...,2]); ds=bg.copy(); ds[...,1]=np.where(bm,np.minimum(bg[...,1],lim),bg[...,1])
        dist=ndimage.distance_transform_edt(al[::4,::4]<.3).repeat(4,0).repeat(4,1)*4; warm=(dist<140*z)&(dist>0)&(ds[...,0]>ds[...,2]+6); ds[...,1]=np.where(warm,np.minimum(ds[...,1],.72*ds[...,0]+.28*ds[...,2]),ds[...,1])
        out.append(np.clip(ds*(1-al[...,None])+wa*al[...,None],0,255).astype(np.uint8))
    return out
APP={}
def app(name,segs):  # segs: list of (t_local, app_time, rate)
    if name not in APP: APP[name]=read(f'app/{name}.mp4',804,1748,FPS)
    A=APP[name]
    def f(t):
        s=[x for x in segs if x[0]<=t][-1]; return A[min(int((s[1]+(t-s[0])*s[2])*FPS),len(A)-1)]
    return f
def cap(txt,y):
    ov=Image.new('RGBA',(OW,OH),(0,0,0,0)); s=80; ft=ImageFont.truetype(FP,s)
    while ft.getlength(txt)>930: s-=2; ft=ImageFont.truetype(FP,s)
    ImageDraw.Draw(ov).text((OW/2,y),txt,font=ft,fill='white',stroke_width=7,stroke_fill=(20,20,20,240),anchor='mm'); return ov
def build(name,shots,track,amb):
    tot=sum(len(f) for f,_,_ in shots)/FPS; M=importlib.import_module('music'); k,bpm,seed=track
    M.make(f'out/{name}',bpm,M.TR[k][1],M.TR[k][2],tot+.02,seed)
    inp=[];fl='';lab=''
    for i,((p,a),(f,_,_)) in enumerate(zip(amb,shots)):
        d=len(f)/FPS; inp+=['-ss',str(a),'-t',f'{d:.4f}','-i',p]
        fl+=f'[{i+2}:a]aresample=44100,aformat=channel_layouts=stereo,apad,atrim=0:{d:.4f},afade=t=in:d=0.08,afade=t=out:st={max(d-.08,0):.4f}:d=0.08,asetpts=PTS-STARTPTS[a{i}];'; lab+=f'[a{i}]'
    fl+=f'{lab}concat=n={len(amb)}:v=0:a=1,volume=0.4[amb];[1:a]volume=0.75[bg];[amb][bg]amix=inputs=2:duration=first,loudnorm=I=-14:TP=-1.5:LRA=9,aresample=44100[o]'
    p=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s','1080x1920','-r',str(FPS),'-i','-','-i',f'out/{name}.wav']+inp+['-filter_complex',fl,'-map','0:v','-map','[o]','-c:v','libx264','-preset','slow','-crf','17','-pix_fmt','yuv420p','-c:a','aac','-b:a','192k','-movflags','+faststart','-t',f'{tot:.4f}',f'out/{name}.mp4'],stdin=subprocess.PIPE)
    for fr,txt,y in shots:
        ov=cap(txt,y)
        for f in fr: im=Image.fromarray(f).convert('RGBA'); im.alpha_composite(ov); p.stdin.write(im.convert('RGB').tobytes())
    p.stdin.close(); p.wait(); print(name,round(tot,2),flush=True)
