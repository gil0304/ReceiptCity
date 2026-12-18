import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
from scipy.io import wavfile
SR=44100; rng=np.random.default_rng(7)
def hz(m): return 440*2**((m-69)/12)
def lp(x,f,o=2): return sosfilt(butter(o,f,'low',fs=SR,output='sos'),x)
def hp(x,f,o=2): return sosfilt(butter(o,f,'high',fs=SR,output='sos'),x)
def env(n,a,d,s=0.0,r=.05):
    t=np.arange(n)/SR; e=np.minimum(1,t/a)*(s+(1-s)*np.exp(-t/d)); k=min(n,int(r*SR)); e[-k:]*=np.linspace(1,0,k); return e
def ep(m,dur,v=1):      # electric piano
    n=int(dur*SR); t=np.arange(n)/SR; f=hz(m)
    return v*env(n,.004,dur*.8,.12,.08)*(np.sin(2*np.pi*f*t+1.3*np.exp(-t*5)*np.sin(2*np.pi*f*t*1.0))+.12*np.sin(2*np.pi*f*14*t)*np.exp(-t*30))*(1+.06*np.sin(2*np.pi*4.5*t))
def pluck(m,dur,v=1,bright=.5):  # Karplus-Strong
    n=int(dur*SR); p=max(2,int(SR/hz(m))); b=lp(rng.uniform(-1,1,p),2500+9000*bright,1); out=np.empty(n); reps=n//p+1
    for k in range(reps):
        out[k*p:(k+1)*p]=b[:len(out[k*p:(k+1)*p])]; b=.4985*(b+np.roll(b,1))
    return v*out*env(n,.002,dur,.0,.04)*1.6
def pizz(m,dur,v=1): return pluck(m,min(dur,.35),v,.15)*1.2
def bell(m,dur,v=1):
    n=int(dur*SR); t=np.arange(n)/SR; f=hz(m); return v*env(n,.002,.35,0,.05)*(np.sin(2*np.pi*f*t)+.35*np.sin(2*np.pi*f*3.0*t)*np.exp(-t*12)+.1*np.sin(2*np.pi*f*5.4*t)*np.exp(-t*20))
def pad(m,dur,v=1):
    n=int(dur*SR); t=np.arange(n)/SR; f=hz(m); x=sum(np.sin(2*np.pi*f*d*t+ph)/(h) for h in (1,2,3) for d,ph in ((h*.997,0),(h*1.003,1))); e=np.minimum(1,t/.25)*np.minimum(1,(dur-t)/.25).clip(0); return v*.3*x*e
def bass(m,dur,v=1):
    n=int(dur*SR); t=np.arange(n)/SR; f=hz(m); return v*env(n,.005,.5,.35,.04)*np.tanh(1.4*np.sin(2*np.pi*f*t)+.25*np.sin(4*np.pi*f*t))
def kick(v=1):
    n=int(.3*SR); t=np.arange(n)/SR; return v*np.sin(2*np.pi*(48*t+5.5*(1-np.exp(-t*28))))*np.exp(-t*11)
def snare(v=1):
    n=int(.22*SR); t=np.arange(n)/SR; return v*(hp(rng.normal(size=n),1200)*.35*np.exp(-t*20)+.4*np.sin(2*np.pi*185*t)*np.exp(-t*25))
def hat(v=1,d=.045):
    n=int(.12*SR); t=np.arange(n)/SR; return v*hp(rng.normal(size=n),7000)*.22*np.exp(-t/d)
def rim(v=1):
    n=int(.06*SR); t=np.arange(n)/SR; return v*.5*np.sin(2*np.pi*1700*t)*np.exp(-t*90)
def clap(v=1):
    n=int(.25*SR); t=np.arange(n)/SR; e=sum(np.where(t>=o,np.exp(-(t-o)*60),0) for o in (0,.011,.022)); return v*.22*hp(lp(rng.normal(size=n),6000),900)*e
CH={'maj7':(0,4,7,11),'m7':(0,3,7,10),'7':(0,4,7,10),'m9':(0,3,7,10,14),'maj9':(0,4,7,11,14),'6':(0,4,7,9),'maj':(0,4,7),'m':(0,3,7)}
class Trk:
    def __init__(s,sec): s.b={k:np.zeros(int((sec+2)*SR)) for k in ('mel','har','bas','drm')}; s.kicks=[]
    def add(s,bus,t,x):
        i=int(t*SR); b=s.b[bus]
        if i>=len(b): return
        x=x[:len(b)-i]; b[i:i+len(x)]+=x
def reverb(x,sec=1.2,mix=.18):
    n=int(sec*SR); ir=[lp(rng.normal(size=n)*np.exp(-np.arange(n)/SR*5/sec),5200) for _ in (0,1)]
    return [x+mix*fftconvolve(x,h/np.sqrt((h**2).sum()))[:len(x)] for h in ir]
def make(name,bpm,prog,style,sec,seed):
    """Loops a 4-bar progression; renders 'sec' seconds that end on a soft fade."""
    global rng; rng=np.random.default_rng(seed); q=60/bpm; T=Trk(sec); bars=int(np.ceil(sec/(4*q)))+1
    scale=style.get('scale',(0,2,4,7,9)); key=style['key']; sw=style.get('swing',0)
    motif=[(rng.choice([0,.5,1,1.5,2,2.5,3,3.5],size=style.get('dens',4),replace=False)) for _ in range(2)]
    for m in motif: m.sort()
    degs=[[int(rng.integers(0,5)) for _ in m] for m in motif]
    for b in range(bars):
        t0=b*4*q; root,qual=prog[b%len(prog)]; ch=[root+i for i in CH[qual]]
        sx=lambda beat: t0+(beat+(sw*.33 if abs(beat%1-.5)<1e-6 else 0))*q
        h=style['har']
        if h=='ep':
            for bt,du in ((0,1.7),(2.5,1.3)):
                for k,n in enumerate(ch): T.add('har',sx(bt)+.012*k,ep(n+60,du*q,.16))
        elif h=='pluckarp':
            pat=[0,2,1,3,2,1,3,2]
            for i in range(8): T.add('har',sx(i/2),pluck(ch[pat[i]%len(ch)]+60,q*1.1,.32,.55))
        elif h=='pizz':
            for i in (0,1,2,3): T.add('har',sx(i+.5),sum(pizz(n+60,q*.5,.22)[:int(.2*SR)] for n in ch[:3]) if q>.2 else 0)
        elif h=='stab':
            for bt in (0,.75,1.5,2.5,3.25):
                for n in ch: T.add('har',sx(bt),ep(n+60,q*.42,.17))
        elif h=='piano':
            for i,bt in enumerate((0,.5,1,1.5,2,2.5,3,3.5)): T.add('har',sx(bt),ep(ch[(i*2)%len(ch)]+60+(12 if i%4==3 else 0),q*1.8,.2))
        if style.get('pad'): 
            for n in ch[:4]: T.add('har',t0,pad(n+48,4*q+.2,.07))
        for bt,du in style['bass']: T.add('bas',sx(bt),bass(root+36+(0 if bt<3 else style.get('walk',0)),du*q,.42))
        for bt in style.get('kick',()): T.add('drm',sx(bt),kick(.75)); T.kicks.append(sx(bt))
        for bt in style.get('snare',()): T.add('drm',sx(bt),snare(.6) if style.get('sn','s')=='s' else (clap(.9) if style['sn']=='c' else rim(.7)))
        for bt in style.get('hat',()): T.add('drm',sx(bt),hat(.55*(1 if bt%1==0 else .7)*rng.uniform(.8,1.1),style.get('hd',.035)))
        if b>=style.get('melin',0):
            mi=(b//1)%2; inst={'pluck':pluck,'bell':bell,'ep':ep,'pizz':pizz}[style['mel']]
            for bt,d in zip(motif[mi],degs[mi]):
                n=key+scale[(d+(b%4==3))%5]+(72 if style['mel']!='pluck' else 67); T.add('mel',sx(bt),inst(n,q*1.2,style.get('mv',.2)))
    n=int(sec*SR); duck=np.ones(len(T.b['har']))
    for k in T.kicks:
        i=int(k*SR); L=int(.22*SR); seg=1-.35*np.exp(-np.arange(L)/SR/.07); e=min(len(duck),i+L)
        if i<e: duck[i:e]=np.minimum(duck[i:e],seg[:e-i])
    har=hp(lp(T.b["har"]*duck,style.get("lpf",9000)),140); mel=T.b['mel']
    L,R=reverb(har*.9+mel,style.get('rv',1.2),style.get('rm',.2)); dr=T.b["drm"]; bs=style.get("bl",.75)*hp(lp(T.b["bas"]*duck,900),40)
    out=np.stack([L+dr+bs,R+dr+bs],1)[:n]
    if style.get('vinyl'): v=lp(hp(rng.normal(size=n),400),5000)*.006; c=(rng.random(n)>.99995)*rng.uniform(-.25,.25,n); out+= (v+lp(c,4000))[:,None]
    f=int(.8*SR); out[-f:]*=np.linspace(1,0,f)[:,None]**1.5; out[:int(.01*SR)]*=np.linspace(0,1,int(.01*SR))[:,None]
    out=np.tanh(out/np.max(np.abs(out))*1.25); out=out/np.max(np.abs(out))*.8
    wavfile.write(f'{name}.wav',SR,(out*32767).astype(np.int16)); return out
LOFI=dict(key=0,bl=.6,har='ep',bass=((0,1.4),(2.5,1.2)),kick=(0,2.5),snare=(1,3),hat=(0,.5,1,1.5,2,2.5,3,3.5),mel='bell',mv=.12,dens=3,melin=1,swing=.55,lpf=3200,vinyl=True,sn='r',rm=.22)
POP=dict(key=0,har='pluckarp',bass=((0,.9),(1.5,.4),(2,.9),(3.5,.4)),kick=(0,1,2,3),snare=(1,3),sn='c',hat=(.5,1.5,2.5,3.5),hd=.06,mel='bell',mv=.15,dens=5,melin=1,lpf=8000)
PIZ=dict(key=0,har='pizz',bass=((0,.4),(1,.4),(2,.4),(3,.4)),kick=(0,2),snare=(1,3),sn='r',hat=(),mel='pizz',mv=.55,dens=5,rm=.14,rv=.7,scale=(0,2,4,5,7),walk=7)
CITY=dict(key=0,har='stab',bass=((0,.5),(.75,.3),(1.5,.5),(2.5,.4),(3.25,.4)),kick=(0,2),snare=(1,3),sn='c',hat=tuple(i/2 for i in range(8)),mel='ep',mv=.16,dens=4,melin=1,pad=True,lpf=6500,walk=7)
RAIN=dict(key=0,bl=.38,har='piano',bass=((0,3.6),),mel='bell',mv=.08,dens=2,melin=2,pad=True,lpf=4200,rv=2.2,rm=.35,vinyl=True)
BOUNCE=dict(key=0,har='stab',bass=((0,.5),(1,.3),(1.5,.5),(2.5,.5),(3.5,.4)),kick=(0,1.5,2.5),snare=(1,3),hat=tuple(i/2 for i in range(8)),mel='pluck',mv=.3,dens=5,lpf=7500,swing=.3)
P1=[(5,'maj9'),(4,'m7'),(2,'m9'),(0,'maj7')]; P2=[(0,'maj'),(7,'maj'),(9,'m'),(5,'maj')]; P3=[(0,'6'),(9,'7'),(2,'m7'),(7,'7')]; P4=[(5,'maj7'),(7,'7'),(4,'m7'),(9,'m7')]; P5=[(9,'m7'),(5,'maj7'),(0,'maj7'),(7,'6')]
TR={'lofi':(84,P1,LOFI,11),'pop':(120,P2,POP,5),'pizz':(116,P3,PIZ,23),'city':(108,P4,CITY,31),'rain':(76,P5,RAIN,41),'bounce':(100,P4,BOUNCE,53)}
if __name__=='__main__':
    for k,(bpm,p,s,sd) in TR.items(): make(k,bpm,p,s,32,sd); print(k)
