import numpy as np,torch,glob,os,csv,re,sys,pickle,json
from train import Net
torch.set_num_threads(2)
FPS=25
def syl(w):
    import unicodedata
    l=''.join(c for c in unicodedata.normalize('NFD',w).lower() if 'a'<=c<='z')
    if not l: return 0
    n=len(re.findall('[aeiouy]+',l))
    if l.endswith('e') and not l.endswith(('le','ee')) and n>1: n-=1
    if l.endswith('ed') and not l.endswith(('ted','ded')) and n>1: n-=1
    if l.endswith('es') and n>1 and not l.endswith(('ses','zes','ches','shes','xes','ces','ges')): n-=1
    return max(1,n)
def units(t): return max(1,sum(syl(w) for w in re.findall(r"[^\W_]+(?:'[^\W_]+)*",t)))
def template(st,tx):
    n=int((st[-1]+15)*FPS); s=np.full(n,.08); u=[units(t) for t in tx]
    g=sorted((b-a)/x for a,b,x in zip(st,st[1:],u) if .5<b-a<12); per=g[len(g)//2] if g else .25; per=min(max(per*.8,.12),.4)
    for i,a in enumerate(st):
        room=st[i+1]-a if i+1<len(st) else 6; L=min(room,max(.8,u[i]*per*1.25))
        i0,i1,i2=int(a*FPS),int((a+L)*FPS),int((a+min(room,L*1.6))*FPS)
        s[i0:i1]=.92; s[i1:i2]=np.maximum(s[i1:i2],.5)
    return s
K=8
def edge(x):
    c=np.concatenate([[0],np.cumsum(x)]); y=np.zeros(len(x)); i=np.arange(K,len(x)-K+1); y[i[i<len(x)]]=((c[i+K]-2*c[i]+c[i-K])/K)[i<len(x)]; return y
PAD=125*FPS
def match(p,heard,tpl,k0,k1):
    """p: chance of singing per frame from the song's start; heard: which frames were heard; lags k0..k1 in frames"""
    n=len(p); idx=np.nonzero(heard)[0]; v=p[idx]; v=v-v.mean(); nv=np.sqrt((v*v).sum())+1e-6
    c=np.concatenate([[0],np.cumsum(heard)]); ok=np.zeros(n,bool); i=np.arange(K,n-K+1); ok[i[i<n]]=((c[i+K]-c[i-K])==2*K)[i<n]
    ie=np.nonzero(ok)[0]; e=edge(np.where(heard,p,0))[ie]; ne=np.sqrt((e*e).sum())+1e-6
    T=np.full(PAD*2+max(n,len(tpl))+16,.05); T[PAD:PAD+len(tpl)]=tpl; E=edge(T); lags=np.arange(k0,k1+1); r=np.empty(len(lags))
    for q,k in enumerate(lags):
        s=T[idx-k+PAD]; s=s-s.mean(); t=E[ie-k+PAD]
        r[q]=.4*(v*s).sum()/(nv*(np.sqrt((s*s).sum())+1e-6))+.6*(e*t).sum()/(ne*(np.sqrt((t*t).sum())+1e-6))
    return lags,r
def feats(lags,r,H):
    i=r.argmax(); far=np.abs(lags-lags[i])>FPS; z=r[np.abs(lags)<=8]
    m=r[i]-(r[far].max() if far.any() else 0); g=r[i]-(z.max() if len(z) else 0); a=np.sqrt(H/60)
    return lags[i]/FPS,[r[i],m,g,np.log(H),m*a,r[i]*a,float(abs(lags[i])>1.5*FPS)]
REF=None
def singing(net,P,ref):
    P=P.astype(np.float32); g=ref/P.sum(0).mean(); x=10*np.log10(g*P+1e-9); x=(x-x.mean(1,keepdims=True))/12
    with torch.no_grad(): lo=net(torch.tensor(x)[None])[0].numpy()
    return 1/(1+np.exp(-np.clip(lo,-4,4)))
def load():
    out=[]
    for f in sorted(glob.glob('/tmp/vad/feat/jl_*.npy')):
        n=os.path.basename(f)[3:-4]; L=[(float(r['start_time']),r['lyrics_line']) for r in csv.DictReader(open(f'/tmp/vad/jl/annotations/lines/{n}.csv'))]
        out.append((n,L,10**(np.load(f).astype(np.float32)/10)))
    return out
if __name__=='__main__':
    ref=float(np.median([ (10**(np.load(f).astype(np.float32)/10)).sum(0).mean() for f in glob.glob('/tmp/vad/feat/tr_*.npy')])); print('ref',ref)
    net=Net(); net.load_state_dict(torch.load('/tmp/vad/'+sys.argv[1])); net.eval()
    rs=np.random.default_rng(21); rows=[]
    W=((0,45),(0,60),(0,90),(0,120),(0,180),(60,120),(60,210))
    for n,L,P in load():
        ps={w:singing(net,P[:,w[0]*50:w[1]*50],ref) for w in W if w[1]*50<=P.shape[1]+300}
        for rep in range(4):
            st=np.array([l[0] for l in L]); keep=rs.random(len(st))>.07
            s2=np.maximum.accumulate(st[keep]+rs.normal(0,.25,keep.sum())); t2=[l[1] for l,k in zip(L,keep) if k]
            wide=rep==3; d=[0,rs.uniform(-10,10),rs.uniform(.6,3)*rs.choice([-1,1]),rs.uniform(3,45)][rep]
            s3=s2-d; ok=s3>0; s3=s3[ok]; t3=[t for t,k in zip(t2,ok) if k]
            if len(s3)<8: continue
            tpl=template(list(s3),t3)
            for w,p in ps.items():
                full=np.full(w[0]*FPS+len(p),0.); full[w[0]*FPS:]=p; h=np.zeros(len(full),bool); h[w[0]*FPS:]=1
                lags,r=match(full,h,tpl,*((-20*FPS,60*FPS) if wide else (-12*FPS,12*FPS)))
                s,x=feats(lags,r,h.sum()/FPS); rows.append((n,rep,w,s-d,s,x))
    pickle.dump(rows,open('/tmp/vad/rows.pkl','wb')); print(len(rows))
