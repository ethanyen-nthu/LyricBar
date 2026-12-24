import numpy as np,pickle
from align import *
from importlib import import_module; noise = import_module("single-lines").noise
from cut import grid,path,S
W=[5.9768,-1.3464,1.5866,0.8733,16.5242,0.5071,-1.3084]; B=-6.0352
def sure(x): return 1/(1+np.exp(-(np.dot(W,x)+B)))
def part(p,tpl,a,b,look=None):
    h=np.zeros(len(p),bool); h[a:b]=1; l,r=match(np.where(h,p,0),h,tpl,-12*FPS,12*FPS); s,x=feats(l,r,h.sum()/FPS); at=lambda v:r[np.abs(l-v*FPS)<=8].max()
    return s,sure(x),r.max(),at
rows=[]; rs=np.random.default_rng(9)
for n,L,p in S:
    tr=np.array([l[0] for l in L]); tx=[l[1] for l in L]; D=len(p)/FPS
    for kind in ('same','cut','cut'):
        for rep in range(2):
            t=noise(('some','loose')[rep],tr,rs); g=rs.uniform(-2,2); u=t-g; x=c=0
            if kind=='cut': c=rs.uniform(.3,.7)*D; x=rs.uniform(1.5,9)*rs.choice([-1,1]); u=u-np.where(tr>c,x,0)
            u=np.maximum.accumulate(u); ok=u>0; uu=u[ok]
            if len(uu)<10: continue
            tpl=template(list(uu),[a for a,k in zip(tx,ok) if k]); lags,G=grid(p,tpl); gain,i0,ii,tc=path(G,0,int(40*FPS))
            if not isinstance(ii,tuple): continue
            s0,p0,_,_=part(p,tpl,0,len(p)); s1,p1,r1,a1=part(p,tpl,0,tc); s2,p2,r2,a2=part(p,tpl,tc,len(p))
            rows.append((kind=='cut',rep,gain,p0,p1,p2,r1-a1(s2),r2-a2(s1),s1-g,s2-g-x,s2-s1,x,tc/FPS-c,D,min(tc,len(p)-tc)/FPS,s0-g))
R=np.array(rows,float); np.save('cut2.npy',R); C=R[:,0]>0
print(len(R),C.sum(),'gain per s med same %.2f cut %.2f'%(np.median(R[~C,2]/R[~C,13]),np.median(R[C,2]/R[C,13])))
good=(abs(R[:,8])<.8)&(abs(R[:,9])<.8)
for P in (.8,.9,.95):
  for m in (.1,.2,.3):
    q=(R[:,4]>P)&(R[:,5]>P)&(R[:,6]>m)&(R[:,7]>m)&(abs(R[:,10])>1); print('both sure>%.2f drop>%.1f | unbroken split %.1f%% | cuts found %.0f%% right %.0f%% place %.1f s (90%%: %.1f)'%(P,m,100*q[~C].mean(),100*q[C].mean(),100*good[q&C].mean(),np.median(abs(R[q&C,12])),np.percentile(abs(R[q&C,12]),90)))
q=(R[:,3]>.95); print('one shift said sure for cut songs: %.0f%%'%(100*q[C].mean()),'and it fits part of it')
