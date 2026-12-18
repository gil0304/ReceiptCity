import sys, os; import comp; from studio import *; from vf import viewfinder
XH=1350
def fill(rect):
    x,y,r=rect
    yy,xx=np.mgrid[0:1280,0:720]; m=((xx-x)**2+(yy-y)**2<r*r).astype(np.float32); m=ndimage.gaussian_filter(m,3)
    def f(im):
        b=r*3; sl=(slice(max(0,y-b),y+b),slice(max(0,x-b),x+b)); im=im.copy(); a=im[sl].astype(np.float32); k=m[sl]; hole=1-(k>.02)
        w=ndimage.gaussian_filter(hole.astype(np.float32),r*.7)+1e-4; s_=np.stack([ndimage.gaussian_filter(a[...,c]*hole,r*.7)/w for c in range(3)],2)
        im[sl]=np.clip(a*(1-k[...,None])+s_*k[...,None],0,255).astype(np.uint8); return im
    return f
def gam(fr,g): 
    lut=(255*(np.arange(256)/255.)**g).astype(np.uint8); return [lut[f] for f in fr]
def ph(p,a,b,app,target,mode,dim=.95,pre=None,sp=1.4,ui=False,zmin=None,ex=1.02,qt=70,asp=None,pk=1.06):
    """phone composite; scaled so the screen is ~target px tall. returns frames and top y"""
    n=round((b-a)*FPS); F=read(p,W,H,FPS,a,b-a+.1)[:n]
    if pre: F=np.array([pre(f) for f in F])
    comp.LR,comp.TS,comp.QT=(.12,.6) if ui else (.12,.88),False,qt
    Q=[quad(f) for f in F]; ok=[i for i,q in enumerate(Q) if q is not None]; Q=np.array([Q[min(ok,key=lambda j:abs(j-i))] for i in range(n)])
    if asp:
        for q in Q:
            u=q[3]-q[0]; u=u/np.linalg.norm(u); w_=q[2]-q[1]; w_=w_/np.linalg.norm(w_); dd=(u+w_)/np.linalg.norm(u+w_); pr=np.array([dd[1],-dd[0]])
            ml=(q[0]+q[3])/2; mr=(q[1]+q[2])/2; wd=(mr-ml)@pr; tp=((q[0]+q[1])/2)@dd; cx=((ml+mr)/2)@pr
            for j,(sx,ly) in enumerate(((-.5,0),(.5,0),(.5,asp),(-.5,asp))): q[j]=pr*(cx+sx*wd)+dd*(tp+ly*wd)
    med=ndimage.median_filter(Q,size=(9,1,1),mode='nearest'); Q=savgol_filter(med,min(17,n//2*2-1),2,axis=0)
    hh=np.median(np.linalg.norm(Q[:,3]-Q[:,0],axis=1)); s=max(OW/W,min(target/hh,2.2*S)); s=max(s,(zmin or 1)*S)
    OHh=OH if mode=='t' else XH
    c=savgol_filter(Q.mean(1),min(61,n//2*2-1),1,axis=0); out=[]; top=[]
    cyf=.56 if mode=='t' else .575
    for i,f in enumerate(F):
        q=Q[i]; ox=min(max(c[i][0]*s-OW/2,0),W*s-OW); oy=min(max(c[i][1]*s-OHh*cyf,0),H*s-OHh)
        bg=np.asarray(Image.fromarray(f).resize((OW,OHh),Image.LANCZOS,box=(ox/s,oy/s,(ox+OW)/s,(oy+OHh)/s))).astype(np.float32)
        ce=q.mean(0); qq=(ce+(q-ce)*ex)*s-np.array([ox,oy]); ce=qq.mean(0); top.append(qq[:,1].min())
        im=Image.fromarray(app(i/FPS)); hpx=np.linalg.norm(qq[3]-qq[0]); tw=int(max(60,min(804,hpx/1748*804*1.15))); im=im.resize((tw,round(tw*1748/804)),Image.LANCZOS); aw,ah=im.size
        wa=np.asarray(im.transform((OW,OHh),Image.PERSPECTIVE,tuple(coeffs(qq,[(0,0),(aw,0),(aw,ah),(0,ah)])),Image.BICUBIC)).astype(np.float32)*dim
        gr=greenness(bg); al=np.clip((gr-15)/45,0,1)
        if ui:
            h4=al[::3,::3]>.4; h4=ndimage.binary_fill_holes(h4); h4=ndimage.binary_closing(h4,iterations=9); skin=(bg[::3,::3,0]>bg[::3,::3,1]+14)&(bg[::3,::3,0]>55); skin=ndimage.binary_opening(skin,iterations=3); skin=ndimage.binary_dilation(skin,iterations=1); h4&=~skin
            cl=np.asarray(Image.fromarray((h4*255).astype(np.uint8)).resize((OW,OHh),Image.BILINEAR))/255.; al=np.maximum(al,cl)
        al=ndimage.gaussian_filter(al,.9)
        def pol(k): m=Image.new('L',(OW,OHh),0); ImageDraw.Draw(m).polygon([tuple(ce+(v-ce)*k) for v in qq],fill=255); return np.asarray(m)/255.
        al=al*pol(pk); bm=pol(sp)>0; lim=np.maximum(bg[...,0],bg[...,2]); ds=bg.copy(); ds[...,1]=np.where(bm,np.minimum(bg[...,1],lim),bg[...,1])
        dist=ndimage.distance_transform_edt(al[::4,::4]<.3).repeat(4,0).repeat(4,1)[:OHh,:OW]*4; dist=np.pad(dist,((0,OHh-dist.shape[0]),(0,OW-dist.shape[1])),mode='edge'); warm=(dist<150)&(dist>0)&(ds[...,0]>ds[...,2]+6); ds[...,1]=np.where(warm,np.minimum(ds[...,1],.58*ds[...,0]+.42*ds[...,2]),ds[...,1])
        out.append(np.clip(ds*(1-al[...,None])+wa*al[...,None],0,255).astype(np.uint8))
    return out,float(np.percentile(top,10))
def pl(p,a,b,mode,z=1.0,cx=.5,cy=.5):
    fr=plain(p,a,b,z,cx,cy)
    if mode=='x': y=int(min(max(OH*(cy if z==1 else .5)-XH/2,0),OH-XH)); fr=[f[y:y+XH] for f in fr]
    return fr
def cp(txt,y,h,size=80):
    ov=Image.new('RGBA',(OW,h),(0,0,0,0)); s=size; ft=ImageFont.truetype(FP,s)
    while ft.getlength(txt)>960: s-=2; ft=ImageFont.truetype(FP,s)
    ImageDraw.Draw(ov).text((OW/2,y),txt,font=ft,fill='white',stroke_width=8,stroke_fill=(20,20,20,245),anchor='mm'); return ov
TX=Image.open('bgd.png').convert('RGB')
def tint(c): return Image.fromarray(np.clip(np.asarray(TX).astype(float)*np.array(c),0,255).astype(np.uint8))
AP={'t1':(14.96,19.58,21.92),'s4':(16.0,20.62,22.96),'s3':(16.21,20.75,23.04),'s7':(16.42,21.04,23.42),'s6':(15.96,19.12,21.46),'s2':(19.62,24.21,26.54)}
def blue(f):
    g=f.copy(); R=g[440:860,380:700].astype(int); m=(R[...,2]-np.maximum(R[...,0],R[...,1])>18)&(R[...,2]>90); m=ndimage.binary_closing(ndimage.binary_opening(m,iterations=1),iterations=3); lab,n=ndimage.label(m)
    if n: sz=ndimage.sum(m,lab,range(1,n+1)); R[lab==1+int(np.argmax(sz))]=(0,255,0)
    g[440:860,380:700]=R; return g.astype(np.uint8)
D={ # app, dir, plain1, plain2, c3, c4, c5, c6, c7 starts, opts
'01_onigiri':dict(a='t1',d='a/',p1=('c1',1.55,{}),p2=('c2',1.5,{}),c3=('../nB' ,6.0),c4=3.6,c5=4.3,c6=3.6,c7=6.2,pre6=blue,bg=(.62,.42,.26),g=1,tr=('lofi',84,11),dim=.93,sp=2.2,
  t=['おにぎりとお茶を買った夜','レシート、捨てる前に','1枚だけ撮る','お店も金額も自動で入って','今日の買い物が、街になる','あとは眺めるだけ','自分の買ったもので、街が育つ'],
  x=['おにぎりとお茶を買った','レシートを撮る','金額まで自動で入る','街になる','自分の買ったもので、街が育つ']),
'02_negi':dict(a='s4',d='b/',p1=('c1',1.7,{}),p2=('c2',1.6,{}),c3=('../nD',6.4),c4=4.1,c5=4.6,c6=3.3,c7=4.4,bg=(.62,.56,.52),g=1,tr=('pizz',104,23),dim=1.0,sp=1.15,
  t=['今日は、ねぎと豆腐','くしゃっとする前に','レシートをパシャ','全部で2,184円、自動で入って','台所の買い物も、街になる','明日は何が建つかな','自分の買ったもので、街が育つ'],
  x=['ねぎと豆腐を買ったら','レシートをパシャ','2,184円、自動で入る','食費のエリアに加わる','自分の買ったもので、街が育つ']),
'03_oshi':dict(a='s3',d='c/',p1=('c1',.7,{}),p2=('c2',1.3,{}),c3=('c3',4.0),c4=6.2,c5=3.5,c6=4.0,c7=4.0,bg=(.8,.55,.36),g=.8,ui=True,tr=('bounce',100,53),dim=.9,sp=2.0,
  t=['推しのグッズを買った日','合計を見るのはこわいけど','レシートは撮る','4,400円、ちゃんと入った','娯楽エリアに加わる','ほぼ、推しの街','自分の買ったもので、街が育つ'],
  x=['推しのグッズを買った','こわいけどレシートを撮る','4,400円、ちゃんと入る','推し活が、街になる','自分の買ったもので、街が育つ']),
'04_cafe':dict(a='s7',d='d/',p1=('c1',5.6,{}),p2=('c2',1.6,{}),c3=('c3',3.4),c4=4.7,c5=3.3,c6=4.0,c7=4.9,bg=(1,1,1),g=1,tr=('pop',112,5),dim=1.0,sp=1.15,
  t=['カフェでひと休み','捨てがちな、このレシート','撮ってみると','店名も金額も自動で入って','カフェ代が、街になる','この1杯も、街の一部','自分の買ったもので、街が育つ'],
  x=['カフェでラテを1杯','レシートを撮ってみると','620円、自動で入る','カフェ代が、街になる','自分の買ったもので、街が育つ']),
'05_overtime':dict(a='s6',d='e/',p1=('c2',.3,dict(z=1.22,cy=.64)),p2=('c2',3.0,dict(z=1.35,cy=.62)),c3=('c3',5.4),c4=4.7,c5=6.6,c6=4.8,c7=5.3,bg=(.4,.29,.22),g=.82,ui=True,qt=40,asp=2.0,z3=1.75,pre4=(130,352,46),pre5=(136,356,46),pre7=(138,352,46),s6=9,tr=('lofi',80,77),dim=.88,sp=2.0,
  t=['残業の夜食は、カップ麺','レシートを発掘','とりあえず撮る','298円、自動で入って','夜食も、街になる','仕事は終わらないけど','自分の買ったもので、街が育つ'],
  x=['残業の夜食はカップ麺','レシートを撮る','298円、自動で入る','夜食も、街になる','自分の買ったもので、街が育つ']),
'06_laundry':dict(a='s2',d='f/',p1=('c1',1.0,{}),p2=('c2',1.3,{}),c3=('c3',2.0),c4=4.4,c5=4.2,c6=3.8,c7=6.0,bg=(.82,.8,.76),g=1,z3=1.6,tr=('city',108,31),dim=1.0,sp=1.4,
  t=['乾くまで、あと30分','待っている間に','レシートを1枚撮る','700円、自動で入って','暮らしの出費も、街になる','乾燥機も街も、まわる','自分の使った分で、街が育つ'],
  x=['乾燥が終わるまで30分','その間にレシートを撮る','700円、自動で入る','暮らしの出費も、街になる','自分の使った分で、街が育つ'])}
def make(name,mode):
    v=D[name]; d=v['d']; T,w1,w2=AP[v['a']]; tg=1080 if mode=='t' else 900; H_=OH if mode=='t' else XH
    VFr=viewfinder(v['a'],tint(v['bg'])); vf=lambda t: VFr[min(int(t*FPS)+10,len(VFr)-1)]
    dur=dict(p1=2.5,p2=2.4,c3=2.6,c4=3.0,c5=3.2,c6=2.5,c7=3.3) if mode=='t' else dict(p1=1.9,c3=2.1,c4=2.7,c5=3.1,c7=3.2)
    cp3=v['c3'][0].replace('../',''); p3=(cp3+'.mp4') if v['c3'][0].startswith('..') else d+cp3+'.mp4'; A=v['a']
    sh=[]; amb=[]
    def add(fr,top,src,a):
        i=len(sh); txt=(v['t'] if mode=='t' else v['x'])[i]; y=330 if mode=='t' else 120
        if top is not None: y=min(y,max(top-95,150 if mode=='t' else 80))
        sh.append((gam(fr,v['g']) if v['g']!=1 else fr,txt,y)); amb.append((src,a))
    for k in dur:
        n=dur[k]
        if k in ('p1','p2'): c,a,o=v[k]; add(pl(d+c+'.mp4',a,a+n,mode,**(dict(cy=.6)|o)),None,d+c+'.mp4',a)
        elif k=='c3': a=v['c3'][1]; f,t=ph(p3,a,a+n,vf,tg*.8,mode,v['dim']*.95,ui=v.get('ui',False),zmin=v.get('z3'),sp=v['sp'],qt=v.get('qt',70),asp=v.get('asp')); add(f,t,p3,a)
        elif k=='c4': a=v['c4']; f,t=ph(d+'c4.mp4',a,a+n,app(A,[(0,T-(n-1.0),1)]),tg,mode,v['dim'],sp=v['sp'],pre=fill(v['pre4']) if 'pre4' in v else None); add(f,t,d+'c4.mp4',a)
        elif k=='c5': a=v['c5']; f,t=ph(d+'c5.mp4',a,a+n,app(A,[(0,T+.5,1),(.7,w1-.1,1)]),tg,mode,v['dim'],sp=v['sp'],pre=fill(v['pre5']) if 'pre5' in v else None); add(f,t,d+'c5.mp4',a)
        elif k=='c6': a=v['c6']; f,t=ph(d+'c6.mp4',a,a+n,app(A,[(0,w2-.2,.8)]),300,mode,v['dim']*.85,sp=v.get('s6',3),ex=1.05,pk=1.3,pre=v.get('pre6')); add(f,1600,d+'c6.mp4',a)
        elif k=='c7': a=v['c7']; f,t=ph(d+'c7.mp4',a,a+n,app(A,[(0,w2-.2,1)]),tg,mode,v['dim'],sp=v['sp'],pre=fill(v['pre7']) if 'pre7' in v else None); add(f,t,d+'c7.mp4',a)
    out=('tk/' if mode=='t' else 'xx/')+name; tot=sum(len(f) for f,_,_ in sh)/FPS; M=importlib.import_module('music'); k,bpm,seed=v['tr']; M.make(out,bpm,M.TR[k][1],M.TR[k][2],tot+.02,seed)
    inp=[];fl='';lab=''
    for i,((p,a),(f,_,_)) in enumerate(zip(amb,sh)):
        dd=len(f)/FPS; inp+=['-ss',str(a),'-t',f'{dd:.4f}','-i',p]; fl+=f'[{i+2}:a]aresample=44100,aformat=channel_layouts=stereo,apad,atrim=0:{dd:.4f},afade=t=in:d=0.08,afade=t=out:st={max(dd-.08,0):.4f}:d=0.08,asetpts=PTS-STARTPTS[a{i}];'; lab+=f'[a{i}]'
    fl+=f'{lab}concat=n={len(amb)}:v=0:a=1,volume=0.4[amb];[1:a]volume=0.75[bg];[amb][bg]amix=inputs=2:duration=first,loudnorm=I=-14:TP=-1.5:LRA=9,aresample=44100[o]'
    p=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'1080x{H_}','-r',str(FPS),'-i','-','-i',out+'.wav']+inp+['-filter_complex',fl,'-map','0:v','-map','[o]','-c:v','libx264','-preset','slow','-crf','17','-pix_fmt','yuv420p','-c:a','aac','-b:a','192k','-movflags','+faststart','-t',f'{tot:.4f}',out+'.mp4'],stdin=subprocess.PIPE)
    last=len(sh)-1
    for j,(fr,txt,y) in enumerate(sh):
        ov=cp(txt,y,H_,80 if mode=='t' else 84)
        if mode=='x' and j==last: ImageDraw.Draw(ov).text((OW/2,XH-60),'Receipt City｜iPhoneアプリ',font=ImageFont.truetype(FP,44),fill='white',stroke_width=5,stroke_fill=(20,20,20,235),anchor='mm')
        for f in fr: im=Image.fromarray(f).convert('RGBA'); im.alpha_composite(ov); p.stdin.write(im.convert('RGB').tobytes())
    p.stdin.close(); p.wait(); print(out,round(tot,2),flush=True)
os.makedirs('tk',exist_ok=True); os.makedirs('xx',exist_ok=True)
make(sys.argv[1],sys.argv[2])
