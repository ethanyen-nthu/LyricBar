import numpy as np,pickle
rows=pickle.load(open('/tmp/vad/rows.pkl','rb'))
N=np.array([r[0] for r in rows]); rep=np.array([r[1] for r in rows]); W=np.array([r[2] for r in rows]); e=np.abs(np.array([r[3] for r in rows])); X=np.array([r[5] for r in rows]); y=(e<.8).astype(float)
def fit(X,y):
    m,s=X.mean(0),X.std(0)+1e-9; Z=np.c_[(X-m)/s,np.ones(len(X))]; w=np.zeros(Z.shape[1])
    for _ in range(80):
        p=1/(1+np.exp(-Z@w)); w+=np.linalg.solve((Z*(p*(1-p))[:,None]).T@Z+2*np.eye(len(w)),Z.T@(y-p)-2*np.r_[w[:-1],0])
    a=w[:-1]/s; return a,w[-1]-(a*m).sum()
def run(sel,tag):
    x,yy,n,ee,ww,rr=X[sel],y[sel],N[sel],e[sel],W[sel],rep[sel]; names=sorted(set(n)); np.random.default_rng(0).shuffle(names); P=np.zeros(len(yy))
    for f in range(8):
        te=np.isin(n,names[f::8]); a,b=fit(x[~te],yy[~te]); P[te]=1/(1+np.exp(-(x[te]@a+b)))
    print(tag,'all right %.0f%% median %.2f'%(100*yy.mean(),np.median(ee)))
    for t in (.9,.95,.97,.985):
        q=P>t; print('  >%.3f said %.0f%% right %.1f%% bad>1.5 %.1f%% median %.2f'%(t,100*q.mean(),100*yy[q].mean(),100*np.mean(ee[q]>1.5),np.median(ee[q])), ' '.join('%d-%d:%.0f/%.0f'%(*w,100*(q&(ww==w).all(1)).sum()/max(1,(ww==w).all(1).sum()),100*yy[q&(ww==w).all(1)].mean() if (q&(ww==w).all(1)).any() else -1) for w in sorted(set(map(tuple,ww)))), '| already right & moved>1.5: %.2f%%'%(100*np.mean((ee>1.5)[(rr==0)]&q[rr==0])))
    a,b=fit(x,yy); print('  coef',a.round(4).tolist(),round(b,4))
run(rep<3,'songs'); run(rep==3,'videos')
