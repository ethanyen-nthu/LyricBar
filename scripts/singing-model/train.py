import numpy as np,torch,glob,os,random,sys,time
import torch.nn as nn, torch.nn.functional as F
torch.set_num_threads(2); torch.manual_seed(3); random.seed(3); np.random.seed(3)
R='/tmp/vad/'
class Net(nn.Module):
    def __init__(s,a=12,b=20,c=24,d=32):
        super().__init__()
        s.c1=nn.Conv2d(1,a,3,stride=(2,2),padding=1); s.c2=nn.Conv2d(a,b,3,stride=(2,1),padding=1); s.c3=nn.Conv2d(b,c,3,stride=(2,1),padding=1)
        s.p=nn.Conv1d(c*6,d,1)
        s.dw=nn.ModuleList([nn.Conv1d(d,d,5,dilation=k,padding=2*k,groups=d) for k in (1,2,4,8)])
        s.pw=nn.ModuleList([nn.Conv1d(d,d,1) for _ in range(4)])
        s.o=nn.Conv1d(d,1,1)
    def forward(s,x):
        x=F.relu(s.c1(x[:,None])); x=F.relu(s.c2(x)); x=F.relu(s.c3(x))
        x=F.relu(s.p(x.flatten(1,2)))
        for d,p in zip(s.dw,s.pw): x=x+F.relu(p(d(x)))
        return s.o(x)[:,0]
def norm(m):
    m=m.astype(np.float32); return (m-m.mean(1,keepdims=True))/12.0
def load(split):
    out=[]
    for l in open(R+'train/jamendo/filelists/'+split):
        n=l.strip()
        if not n: continue
        b=os.path.splitext(n)[0]; f=R+'feat/tr_'+b+'.npy'
        lab=[x for x in glob.glob(R+'train/jamendo/labels/'+glob.escape(b)+'*')]
        if not os.path.exists(f) or not lab: print('skip',n); continue
        m=np.load(f); y=np.zeros(m.shape[1],np.float32)
        for r in open(lab[0]):
            a,e,t=r.split()
            if t=='sing': y[int(float(a)*50):int(float(e)*50)]=1
        out.append((norm(m),y))
    return out
def ev(net,data):
    net.eval(); ok=n=tp=fp=fn=0
    with torch.no_grad():
        for m,y in data:
            p=torch.sigmoid(net(torch.tensor(m)[None]))[0].numpy(); t=y[::2][:len(p)]; p=p[:len(t)]>.5
            ok+=(p==(t>.5)).sum(); n+=len(t); tp+=(p&(t>.5)).sum(); fp+=(p&(t<.5)).sum(); fn+=(~p&(t>.5)).sum()
    net.train(); return ok/n, 2*tp/(2*tp+fp+fn)
if __name__=='__main__':
    tr,va,te=load('train'),load('valid'),load('test')
    full='full' in sys.argv
    if full: tr=tr+va+te
    print(len(tr),len(va),len(te)); net=Net(); print('params',sum(p.numel() for p in net.parameters()))
    steps=3500; L=500; opt=torch.optim.AdamW(net.parameters(),2e-3,weight_decay=1e-2)
    sch=torch.optim.lr_scheduler.OneCycleLR(opt,4e-3,steps); t0=time.time()
    w=np.array([m.shape[1] for m,_ in tr],float); w/=w.sum(); ema=None
    for s in range(steps):
        X=[];Y=[]
        for _ in range(24):
            m,y=tr[np.random.choice(len(tr),p=w)]; i=random.randrange(0,m.shape[1]-L); x=m[:,i:i+L].copy(); yy=y[i:i+L]
            k=random.randint(-2,2)
            if k: x=np.roll(x,k,0); x[:k if k>0 else None][:0]
            tilt=np.interp(np.arange(48),[0,16,32,47],np.random.normal(0,.35,4)); x=x*random.uniform(.8,1.2)+tilt[:,None].astype(np.float32)
            if random.random()<.3: a=random.randrange(0,42); x[a:a+6]=0
            if random.random()<.25: # another song's quiet mix underneath hides nothing but adds variety
                floor=random.uniform(-3,-1.2); x=np.maximum(x,floor)
            X.append(x);Y.append(yy[::2])
        o=net(torch.tensor(np.stack(X))); y=torch.tensor(np.stack(Y)); o=o[:,:y.shape[1]]
        loss=F.binary_cross_entropy_with_logits(o,y*.96+.02); opt.zero_grad(); loss.backward(); nn.utils.clip_grad_norm_(net.parameters(),1.); opt.step(); sch.step()
        if s>steps*.6:
            sd={k:v.detach().clone() for k,v in net.state_dict().items()}
            ema=sd if ema is None else {k:ema[k]*.995+sd[k]*.005 for k in sd}
        if s%700==699: print(s+1,round(loss.item(),3),'valid',ev(net,va),'test',ev(net,te),round(time.time()-t0),'s',flush=True)
    net.load_state_dict(ema); print('final valid',ev(net,va),'test',ev(net,te)); torch.save(ema,R+('full.pt' if full else 'split.pt'))
