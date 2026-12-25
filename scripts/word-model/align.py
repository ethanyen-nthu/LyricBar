import sys,os,glob,csv,numpy as np,json
import espeakng_loader
from phonemizer.backend.espeak.wrapper import EspeakWrapper
EspeakWrapper.set_library(espeakng_loader.get_library_path()); 
try: EspeakWrapper.set_data_path(espeakng_loader.get_data_path())
except Exception as e: print(e)
from phonemizer.backend import EspeakBackend
from phonemizer.separator import Separator
import re
PD=['a','aɪ','aʊ','b','d','dʒ','e','ee','eɪ','eː','f','h','i','iː','j','k','l','m','n','o','oʊ','oː','p','r','s','ss','t','ts','tʃ','tː','u','uː','v','w','x','y','z','æ','ç','ð','ŋ','ɐ','ɑː','ɑːɹ','ɑ̃','ɔ','ɔː','ɔ̃','ə','ɚ','ɛ','ɛ̃','ɜ','ɜː','ɡ','ɣ','ɪ','ɲ','ɹ','ɾ','ʁ','ʃ','ʊ','ʊɹ','ʌ','ʒ','ʝ','β','θ',' ']
I={p:i for i,p in enumerate(PD)}
RES=256/22050*3
langs={'English':'en-us','French':'fr-fr','German':'de','Italian':'it','Spanish':'es'}
B={k:EspeakBackend(v) for k,v in langs.items()}
def ids(p):
    out=[]
    for q in p.split(';'):
        q=re.sub('[ˈˌ]','',q).strip()
        if not q: continue
        if q in I: out.append(I[q]); continue
        # long units split into known ones, longest first
        while q:
            for n in range(min(4,len(q)),0,-1):
                if q[:n] in I: out.append(I[q[:n]]); q=q[n:]; break
            else: q=q[1:]
    return out
def phones(words,lang):
    c=[re.sub(r"[;:,.!\"?()\-]",' ',w).lower().replace('’',"'").strip() for w in words]
    o=B[lang].phonemize([x or 'a' for x in c],separator=Separator(phone=';',word=' '),strip=True)
    return [ids(p.replace(' ',';')) or [I['ə']] for p in o]
def align(P,words):
    """P frames x 72 log probabilities; words: list of phone lists. Start frame for each word (plus end)."""
    seq=[];first=[]
    for k,w in enumerate(words):
        if k: seq.append(I[' '])
        first.append(len(seq)); seq+=w
    N=len(seq);T=len(P);S=2*N+1
    lab=np.full(S,71); lab[1::2]=seq
    same=np.zeros(S,bool)
    for j in range(1,N): same[2*j+1]=False
    s=np.full(S,-1e9); s[0]=P[0,71]; s[1]=P[0,seq[0]]
    bp=np.zeros((T,S),np.int8)
    for t in range(1,T):
        a=s; b=np.concatenate(([-1e9],s[:-1])); c=np.concatenate(([-1e9,-1e9],s[:-2])); c[0::2]=-1e9
        m=np.stack([a,b,c]); k=m.argmax(0); s=m[k,np.arange(S)]+P[t,lab]; bp[t]=k
    y=S-1 if s[S-1]>s[S-2] else S-2; path=np.zeros(T,int)
    for t in range(T-1,-1,-1):
        path[t]=y; y-=int(bp[t,y])
    st=[]
    for f in first:
        w=np.where(path>=2*f+1)[0]; st.append(w[0] if len(w) else T-1)
    return st,path,seq
if __name__=='__main__':
    L={r['Filepath'][:-4]:r['Language'] for r in csv.DictReader(open('/tmp/vad/jl/JamendoLyrics.csv'))}
    tot=[];per=[]
    for f in sorted(glob.glob('/tmp/wa/post/*.npy')):
        n=os.path.basename(f)[:-4]
        P=np.load(f).astype(np.float32); P=np.maximum(P,-14)
        lines=[r for r in csv.DictReader(open(f'/tmp/vad/jl/annotations/lines/{n}.csv'))]
        W=[float(r['word_start']) for r in csv.DictReader(open(f'/tmp/vad/jl/annotations/words/{n}.csv'))]
        words=[l['lyrics_line'].split() for l in lines]
        if sum(map(len,words))!=len(W): print('count',n,sum(map(len,words)),len(W)); continue
        lang=L.get(n,'English'); e=[];i=0
        for k,l in enumerate(lines):
            ws=words[k]; 
            if not ws: continue
            a=float(l['start_time']);b=float(l['end_time'])
            nx=float(lines[k+1]['start_time']) if k+1<len(lines) else b+1
            lo=max(0,int((a-.4)/RES)); hi=min(len(P),int((max(b,min(nx,b+1))+.3)/RES))
            ph=phones(ws,lang)
            if hi-lo<sum(map(len,ph))+len(ph): e+=[9]*len(ws); i+=len(ws); continue
            st,_,_=align(P[lo:hi],ph)
            e+=[(lo+s)*RES-t for s,t in zip(st,W[i:i+len(ws)])]; i+=len(ws)
        e=np.array(e); per.append((n,lang,np.median(np.abs(e)),np.mean(np.abs(e)<.3),np.median(e))); tot.append(e)
    for p in sorted(per,key=lambda p:p[3])[:12]: print('%-50s %-8s med %.2f  within .3: %.2f  lean %.2f'%p)
    for lg in ['All']+list(langs):
        a=np.concatenate([t for t,p in zip(tot,per) if lg in('All',p[1])]); x=np.abs(a)
        print(lg,len(a),'median',round(np.median(x),3),'lean',round(np.median(a),3),*['<%.2f %.3f'%(q,np.mean(x<q)) for q in(.1,.15,.2,.3,.5)])
    np.save('/tmp/wa/err.npy',np.concatenate(tot))
