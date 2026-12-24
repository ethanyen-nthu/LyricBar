import numpy as np,torch,pickle,os
from align import *
ref=0.014166; net=Net(); net.load_state_dict(torch.load('full.pt')); net.eval()
f='lsongs.pkl'
if not os.path.exists(f):
    S=[]
    for n,L,P in load(): S.append((n,L,singing(net,P,ref)))
    pickle.dump(S,open(f,'wb'))
S=pickle.load(open(f,'rb'))
import csv
ends={n:[float(r['end_time']) for r in csv.DictReader(open(f'jl/annotations/lines/{n}.csv'))] for n,_,_ in S}
# what does the detector do around a true line start, by the pause before it?
G=[]
for n,L,p in S:
    c=np.concatenate([[0],np.cumsum(p)]); m=lambda a,b:(c[np.clip(b,0,len(p))]-c[np.clip(a,0,len(p))])/max(1,b-a)
    for i,(t,x) in enumerate(L):
        gap=t-(ends[n][i-1] if i else 0); k=int(round(t*FPS))
        if k<30 or k>len(p)-30: continue
        d=np.arange(-50,51); w=10
        e=np.array([m(k+q,k+q+w)-m(k+q-w,k+q) for q in d]); j=e.argmax(); G.append((gap,d[j]/FPS,e[j],e[50]))
G=np.array(G)
for a,b in ((-9,.15),(.15,.5),(.5,1),(1,2),(2,5),(5,99)):
    g=G[(G[:,0]>a)&(G[:,0]<=b)]; print('pause %.2f-%.2f: %d lines, strongest rise off by median %.2f, within .2s %.0f%%, mean rise at the true start %.2f'%(a,b,len(g),np.median(abs(g[:,1])),100*np.mean(abs(g[:,1])<.21),g[:,3].mean()))
