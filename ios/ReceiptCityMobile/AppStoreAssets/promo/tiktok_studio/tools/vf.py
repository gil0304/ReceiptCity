from PIL import Image, ImageDraw, ImageFont, ImageFilter
import numpy as np
W6='/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc'; W3='/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc'
R={'t1':('コンビニ ほしぞら','21:12',[('おにぎり 鮭',150),('緑茶 500ml',198)]),
's4':('スーパーみどり','18:22',[('長ねぎ',198),('絹豆腐',98),('鶏むね肉',742),('たまご 10個',288),('牛乳 1L',258),('お米 1kg',600)]),
's3':('グッズショップ 星屑','18:40',[('アクリルスタンド',1980),('缶バッジ',660),('クリアファイル',440),('ポーチ',1320)]),
's7':('カフェ つむぎ','14:08',[('アイスラテ',620)]),
's6':('コンビニ ほしぞら','21:47',[('カップ麺',298)]),
's2':('コインランドリー 泡','22:05',[('乾燥 30分',700)])}
def receipt(k):
    n,t,it=R[k]; w=560; h=470+64*len(it); im=Image.new('RGB',(w,h),(250,249,245)); d=ImageDraw.Draw(im); f=lambda s,b=False: ImageFont.truetype(W6 if b else W3,s)
    d.text((w/2,62),n,font=f(40,1),fill=(40,40,40),anchor='mm'); d.text((w/2,118),'領 収 書',font=f(28),fill=(60,60,60),anchor='mm')
    d.text((40,172),f'2026年12月02日 {t}',font=f(25),fill=(70,70,70),anchor='lm'); d.line((36,206,w-36,206),fill=(120,120,120),width=2)
    y=250
    for a,b in it: d.text((40,y),a,font=f(30),fill=(50,50,50),anchor='lm'); d.text((w-40,y),f'¥{b:,}',font=f(30),fill=(50,50,50),anchor='rm'); y+=64
    d.line((36,y-18,w-36,y-18),fill=(120,120,120),width=2); tot=sum(b for _,b in it)
    d.text((40,y+30),'合計',font=f(42,1),fill=(30,30,30),anchor='lm'); d.text((w-40,y+30),f'¥{tot:,}',font=f(46,1),fill=(30,30,30),anchor='rm')
    d.text((w/2,y+110),'ありがとうございました',font=f(24),fill=(90,90,90),anchor='mm')
    a=np.asarray(im).astype(float); gr=np.linspace(1.0,.93,h)[:,None,None]; a=a*gr+np.random.default_rng(1).normal(0,1.6,a.shape); return Image.fromarray(a.clip(0,255).astype('uint8')),tot
def viewfinder(k,bgimg,n=120):
    """frames (804x1748) of a camera preview with slight hand shake"""
    rc,_=receipt(k); rng=np.random.default_rng(3); out=[]
    bg=bgimg.resize((1100,1500),Image.LANCZOS).filter(ImageFilter.GaussianBlur(2))
    for i in range(n):
        dx=9*np.sin(i/17)+4*np.sin(i/7); dy=7*np.sin(i/13+1); z=1+.02*np.sin(i/40)
        fr=Image.new('RGB',(804,1748),(0,0,0)); pv=bg.crop((140+int(dx),150+int(dy),140+int(dx)+804,150+int(dy)+1250)).copy()
        r=rc.resize((int(rc.width*z*1.02),int(rc.height*z*1.02)),Image.LANCZOS).convert('RGBA').rotate(-2.2+.3*np.sin(i/19),expand=True,resample=Image.BICUBIC)
        x=int(402-r.width/2-dx); y=int(625-r.height/2-dy); sh=Image.new('RGBA',pv.size,(0,0,0,0)); sh.paste((0,0,0,110),(x+10,y+14),r.split()[3]); sh=sh.filter(ImageFilter.GaussianBlur(10)); pv=Image.alpha_composite(pv.convert('RGBA'),sh); pv.alpha_composite(r,(x,y))
        fr.paste(pv.convert('RGB'),(0,150)); d=ImageDraw.Draw(fr)
        d.text((48,96),'キャンセル',font=ImageFont.truetype(W3,38),fill='white',anchor='lm'); d.ellipse((402-68,1575-68,402+68,1575+68),outline='white',width=9); d.ellipse((402-54,1575-54,402+54,1575+54),fill='white'); out.append(np.asarray(fr))
    return np.array(out)
if __name__=='__main__':
    import subprocess
    subprocess.run(['ffmpeg','-v','error','-y','-ss','3','-i','b/c2.mp4','-frames:v','1','-vf','crop=420:300:60:960','bgb.png']); subprocess.run(['ffmpeg','-v','error','-y','-ss','3','-i','a/c2.mp4','-frames:v','1','-vf','crop=300:260:330:980','bga.png'])
    s=Image.new('RGB',(804*3//3,580)); 
    for j,(k,b) in enumerate((('t1','bga.png'),('s4','bgb.png'))): s.paste(Image.fromarray(viewfinder(k,Image.open(b).convert('RGB'),1)[0]).resize((267,580)),(j*280,0))
    for k in R: print(k,receipt(k)[1])
    s.save('vf.png')
