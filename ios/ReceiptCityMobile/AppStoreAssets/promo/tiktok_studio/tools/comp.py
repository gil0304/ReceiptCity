import subprocess, numpy as np, sys
from PIL import Image
from scipy import ndimage
from scipy.signal import savgol_filter
W,H=720,1280; S=1080/720; OW,OH=1080,1920
def read(path,w,h,fps,ss=0,t=None):
    c=['ffmpeg','-v','error','-ss',str(ss)]+(['-t',str(t)] if t else [])+['-i',path,'-vf',f'fps={fps},scale={w}:{h}:flags=lanczos','-f','rawvideo','-pix_fmt','rgb24','-']
    b=subprocess.run(c,capture_output=True).stdout
    return np.frombuffer(b,np.uint8).reshape(-1,h,w,3)
def greenness(f):
    f=f.astype(np.float32); return f[...,1]-np.maximum(f[...,0],f[...,2])
def line(xs,ys):  # robust y=ax+b
    for _ in range(6):
        a,b=np.polyfit(xs,ys,1); r=np.abs(ys-a*xs-b); k=r<max(1.5,np.percentile(r,75))
        if k.sum()<8: break
        xs,ys=xs[k],ys[k]
    return np.polyfit(xs,ys,1)
LR=(.12,.88)
TS=False
QT=70
def quad(f):
    g=greenness(f)>QT
    lab,n=ndimage.label(g)
    if n==0: return None
    sz=ndimage.sum(g,lab,range(1,n+1)); m=lab==(1+int(np.argmax(sz)))
    if sz.max()<900: return None
    ys,xs=np.nonzero(m); y0,y1,x0,x1=ys.min(),ys.max(),xs.min(),xs.max()
    # rotate frame by principal axis so edges are near axis aligned
    c=np.array([xs.mean(),ys.mean()]); u,s,vt=np.linalg.svd(np.c_[xs,ys][::max(1,len(xs)//4000)]-c,full_matrices=False)
    ax=vt[0]; ax=ax if ax[1]>0 else -ax; px=np.array([ax[1],-ax[0]])
    d=np.c_[xs,ys]-c; v=d@ax; h=d@px
    def edge(a,b,lo,hi,fn):
        bins=np.linspace(lo,hi,60); X=[];Y=[]
        for i in range(59):
            k=(a>=bins[i])&(a<bins[i+1])
            if k.sum()>2: X.append((bins[i]+bins[i+1])/2); Y.append(fn(b[k]))
        return line(np.array(X),np.array(Y))
    vl,vh=v.min(),v.max(); hl,hh=h.min(),h.max(); vr,hr=vh-vl,hh-hl
    L=edge(v,h,vl+LR[0]*vr,vl+LR[1]*vr,np.min); R=edge(v,h,vl+LR[0]*vr,vl+LR[1]*vr,np.max)
    if TS:
        kk=((h>hl+.1*hr)&(h<hl+.24*hr))|((h>hl+.76*hr)&(h<hl+.9*hr)); hT,vT=h[kk],v[kk]
    else: hT,vT=h,v
    T=edge(hT,vT,hl+(.1 if TS else .3)*hr,hh-(.1 if TS else .3)*hr,np.min); B=edge(h,v,hl+.3*hr,hh-.3*hr,np.max)
    def inter(hv,vh_): # h=a v+b ; v=c h+d
        a,b=hv;cc,dd=vh_; vv=(cc*b+dd)/(1-cc*a); return c+ax*vv+px*(a*vv+b)
    return np.array([inter(L,T),inter(R,T),inter(R,B),inter(L,B)])
def coeffs(dst,src):
    A=[];b=[]
    for (x,y),(X,Y) in zip(dst,src):
        A+=[[x,y,1,0,0,0,-X*x,-X*y],[0,0,0,x,y,1,-Y*x,-Y*y]]; b+=[X,Y]
    return np.linalg.solve(np.array(A,float),np.array(b,float))
def smooth(q,w=9):
    w=min(w,len(q)-(1-len(q)%2)); return savgol_filter(q,w,2,axis=0) if w>=5 else q
def composite(clip,ss,t,app,fps=24,expand=1.012,dim=1.0):
    F=read(clip,W,H,fps,ss,t); Q=[]; 
    for f in F: Q.append(quad(f))
    ok=[i for i,q in enumerate(Q) if q is not None]
    Q=np.array([Q[min(ok,key=lambda j:abs(j-i))] for i in range(len(F))]); Q=smooth(Q)
    out=[]
    for i,f in enumerate(F):
        q=Q[i]; c=q.mean(0); q=c+(q-c)*expand
        bg=np.asarray(Image.fromarray(f).resize((OW,OH),Image.LANCZOS)).astype(np.float32)
        a=app(i/fps); ah,aw=a.shape[:2]
        wimg=Image.fromarray(a).transform((OW,OH),Image.PERSPECTIVE,tuple(coeffs(q*S,[(0,0),(aw,0),(aw,ah),(0,ah)])),Image.BICUBIC)
        wa=np.asarray(wimg).astype(np.float32)*dim
        g=greenness(bg); al=np.clip((g-18)/60,0,1); al=ndimage.gaussian_filter(al,.8)
        poly=Image.new('L',(OW,OH),0)
        from PIL import ImageDraw
        ce=q.mean(0); ImageDraw.Draw(poly).polygon([tuple((ce+(p-ce)*1.09)*S) for p in q],fill=255)
        al=al*(np.asarray(poly)/255.)
        near=np.maximum(al,ndimage.gaussian_filter(al,5)>.02)
        ds=bg.copy(); lim=np.maximum(bg[...,0],bg[...,2]); ds[...,1]=np.where(near>0,np.minimum(bg[...,1],lim),bg[...,1])
        o=ds*(1-al[...,None])+wa*al[...,None]
        out.append(np.clip(o,0,255).astype(np.uint8))
    return out,Q
