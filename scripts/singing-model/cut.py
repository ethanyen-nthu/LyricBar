import numpy as np,pickle,sys
from align import *
from importlib import import_module; noise = import_module("single-lines").noise
S=pickle.load(open('lsongs.pkl','rb'))
def grid(p,tpl,R=12,we=3.0):
    """how well every moment fits every shift"""
    n=len(p); lags=np.arange(-R*FPS,R*FPS+1); PAD=R*FPS+20
    T=np.full(n+2*PAD+20,.05); m=min(len(tpl),n+PAD); T[PAD:PAD+m]=tpl[:m]; E=edge(T); e=edge(p); L=np.empty((len(lags),n))
    m0=p.mean(); P=np.clip(p,.02,.98)
    for q,k in enumerate(lags):
        s=T[PAD-k:PAD-k+n]; t=E[PAD-k:PAD-k+n]
        L[q]=(P*np.log(s/m0)+(1-P)*np.log((1-s)/(1-m0)))+we*e*t
    return lags,L
def path(L,C,minlen):
    """best piecewise constant shift with at most one change: returns gain over constant, i1,i2,t"""
    n=L.shape[1]; c=np.cumsum(L,1); tot=c[:,-1]; best=tot.max(); i0=tot.argmax()
    ts=np.arange(minlen,n-minlen,5); 
    if not len(ts): return 0,i0,i0,0
    a=c[:,ts]; b=tot[:,None]-a; s=a.max(0)+b.max(0); j=s.argmax()
    return s[j]-best,i0,(a[:,j].argmax(),b[:,j].argmax()),ts[j]
if __name__=='__main__':
    rows=[]
    for we in (1.5,4.):
        rs=np.random.default_rng(9); rows=[]
        for n,L,p in S:
            tr=np.array([l[0] for l in L]); tx=[l[1] for l in L]; D=len(p)/FPS
            for kind in ('same','cut'):
              for rep in range(2):
                t=noise(('some','loose')[rep],tr,rs); g=rs.uniform(-2,2); u=t-g; x=0; c=0
                if kind=='cut': c=rs.uniform(.3,.7)*D; x=rs.uniform(2,9)*rs.choice([-1,1]); u=u-np.where(tr>c,x,0); 
                o=np.argsort(u,kind='stable'); u=np.maximum.accumulate(u); 
                ok=u>0; uu=u[ok]; 
                if len(uu)<10: continue
                tpl=template(list(uu),[a for a,k in zip(tx,ok) if k]); lags,G=grid(p,tpl,we=we); gain,i0,ii,tc=path(G,0,int(25*FPS))
                s1,s2=(lags[ii[0]]/FPS,lags[ii[1]]/FPS) if isinstance(ii,tuple) else (lags[i0]/FPS,)*2
                rows.append((kind=='cut',rep,gain,s1-g,s2-g-x,s2-s1,x,tc/FPS-c,D))
        R=np.array(rows,float); np.save(f'cut_{we}.npy',R); C=R[:,0]>0; j=np.abs(R[:,5])>1.2
        for th in (10,20,30,40,60,80):
            q=(R[:,2]>th)&j; good=(np.abs(R[:,3])<.8)&(np.abs(R[:,4])<.8)
            print('we',we,'gain>%d'%th,'| unbroken songs split by mistake %.1f%%'%(100*q[~C].mean()),'| cut songs found %.0f%%, right %.0f%%, place off by median %.1f s'%(100*q[C].mean(),100*good[q&C].mean() if (q&C).any() else 0,np.median(np.abs(R[q&C,7])) if (q&C).any() else 0))
