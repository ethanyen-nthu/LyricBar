import numpy as np,pickle,itertools
from align import *
S=pickle.load(open('lsongs.pkl','rb'))
def rises(p,w=10):
    c=np.concatenate([[0],np.cumsum(p)]); n=len(p); k=np.arange(n); f=lambda a,b:(c[np.clip(b,0,n)]-c[np.clip(a,0,n)])/w
    b,a=f(k-w,k),f(k,k+w); return a-b,b,a
def refine(p,t,E0=.45,before=.35,after=.65,reach=1.5,small=.3,gapneed=.0):
    """t: line starts, already shifted. Returns how far to move each (0: leave)"""
    e,b,a=rises(p); R=int(reach*FPS); d=np.zeros(len(t)); W=5
    pk=[k for k in range(12,len(p)-12) if e[k]>=E0 and b[k]<=before and a[k]>=after and e[k]==e[max(0,k-W):k+W+1].max()]
    pk=np.array(pk)
    if not len(pk): return d
    # every rise belongs to the line nearest to it, every line takes a rise only if it is the only one near
    own=[int(np.abs(np.array(t)-k/FPS).argmin()) for k in pk]
    for i,x in enumerate(t):
        near=[k for k in pk if abs(k-x*FPS)<=R]; mine=[k for k,o in zip(pk,own) if o==i and abs(k-x*FPS)<=R]
        if len(near)!=1 or len(mine)!=1: continue
        q=mine[0]/FPS-x
        if abs(q)<small: continue
        lo=t[i-1]+.3 if i else 0; hi=t[i+1]-.3 if i+1<len(t) else 1e9
        if lo<x+q<hi: d[i]=q
    return d
def noise(kind,t,rs):
    t=t.copy()
    if kind=='clean': return t
    if kind=='some': t+=rs.normal(0,.12,len(t)); q=rs.random(len(t))<.1; t[q]+=rs.uniform(.5,1.5,q.sum())*rs.choice([-1,1],q.sum())
    if kind=='loose': t+=rs.normal(0,.35,len(t))
    return np.maximum.accumulate(t)
def test(**k):
    o=[]
    for kind in ('clean','some','loose'):
        rs=np.random.default_rng(4); B=[];A=[];M=[]
        for n,L,p in S:
            tr=np.array([l[0] for l in L]); t=noise(kind,tr,rs); med=np.median(t-tr)*0
            d=refine(p,list(t),**k); ok=tr<len(p)/FPS-1; B+=list(abs(t-tr)[ok]); A+=list(abs(t+d-tr)[ok]); M+=list((d!=0)[ok])
        B,A,M=map(np.array,(B,A,M)); big=B>.5
        o.append('%s: moved %.1f%% better %.0f%% worse by>.2 %.0f%%(%.1f%% of all) | off>.5: %.1f%%->%.1f%%'%(kind,100*M.mean(),100*np.mean(A[M]<B[M]) if M.any() else 0,100*np.mean(A[M]>B[M]+.2) if M.any() else 0,100*np.mean(M&(A>B+.2)),100*big.mean(),100*np.mean(A>.5)))
    return o
if __name__=='__main__':
    for k in (dict(),dict(E0=.55,before=.25,after=.75),dict(E0=.65,before=.2,after=.8),dict(E0=.65,before=.2,after=.8,small=.4),dict(E0=.75,before=.15,after=.85,small=.4),dict(E0=.55,before=.25,after=.75,reach=1.0,small=.4)):
        print(k); [print('   ',x) for x in test(**k)]
