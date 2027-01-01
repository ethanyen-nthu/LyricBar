# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Makes the file of the two small networks smaller (13.6 MB to 5.0) without harm to what they hear:
#   gcc -O2 -shared -fPIC -o rans.so rans.c
#   tight.py <written by export.py> <folder of songs: 22,050 samples a second, one channel, 32-bit floats, .f32> <out>
# 1. The networks are run on the songs (30 with free licences, none of those the result is judged on, and 14 that asia.py makes of
#    Mandarin, Cantonese, Japanese and Korean speech over them) to see how much every output matters to the answer and how the inputs of each large table move together.
# 2. Every number of a large table becomes a whole multiple of a step that is fine where it matters. What rounding leaves over is carried
#    on to the inputs still to come, which make up for it (GPTQ, Frantar et al. 2022); what is left on average goes into the bias.
#    How fine each table is was found by rounding one at a time to six sizes, and taking for each the size with the same gain for a byte.
# 3. The small tables are rounded to a share of each row's own size, and all whole numbers are written in as few bits as their odds allow (rANS).
import sys,glob,struct,numpy as np,torch,torch.nn.functional as F
from coded import coded
CHUNK,STEPS=1024*512,682
FINE={'c3':.16,'c4':.08,'c5':.16,'d0':.16,'d1':.16,'d2':.16,'d3':.16,'fc':.08,'r0f.x':.04,'r0b.x':.04,'r0f.h':.08,'r0b.h':.04,'r1f.x':.04,'r1b.x':.04,'r2f.x':.04,'r2b.x':.04,'out':.04}
SHARE={k:.02 for k in('c0.w','c1.w','c2.w','d4.w','d5.w','e1.w','e2.w')}; DAMP=.05
PLACES={'c3':2*32*64,'c4':2*16*32,'c5':2*8*16,'d0':2*16*32,'d1':2*32*64,'d2':2*64*128,'d3':2*128*256}
def load(path):
    d=open(path,'rb').read(); assert d[:4]==b'LBW1'; n,at,T=struct.unpack('<I',d[4:8])[0],8,[]
    for _ in range(n):
        l=d[at]; k=d[at+1:at+1+l].decode(); small,r,c=struct.unpack('<BII',d[at+1+l:at+10+l]); at+=10+l
        if small: s=np.frombuffer(d,'<f4',r,at); v=np.frombuffer(d,np.int8,r*c,at+4*r).reshape(r,c)*s[:,None]; at+=4*r+r*c
        else: v=np.frombuffer(d,'<f4',r*c,at).reshape(r,c); at+=4*r*c
        T.append((k,np.array(v,np.float32)))
    return T

# The networks as `WordNet` runs them, written out plainly
def bank():
    mel=lambda f:2595*np.log10(1+f/700); e=700*(10**(mel(11025)*np.arange(130)/129/2595)-1); f=np.arange(257)*11025/256
    return torch.tensor(np.stack([np.maximum(0,np.minimum((f-e[b])/(e[b+1]-e[b]),(e[b+2]-f)/(e[b+2]-e[b+1]))) for b in range(128)]),dtype=torch.float32)
class Net:
    see=staticmethod(lambda k,x,o:o)
    def __init__(s,T): s.W={k:torch.tensor(v) for k,v in T}; s.bank=bank(); s.w2=torch.hann_window(2048); s.w5=torch.hann_window(512)
    def conv(s,x,i): w=s.W[f'c{i}.w']; x=F.pad(x,(1,2,1,2)); return s.see(f'c{i}',x,F.conv2d(x,w.reshape(w.shape[0],-1,5,5),s.W[f'c{i}.b'][0],stride=2))
    def up(s,x,i): w=s.W[f'd{i}.w']; return s.see(f'd{i}',x,F.conv_transpose2d(x,w.reshape(w.shape[0],-1,5,5).transpose(0,1),s.W[f'd{i}.b'][0],stride=2)[:,:,1:1+2*x.shape[2],1:1+2*x.shape[3]])
    def scale(s,x,i): return x*s.W[f'n{i}.a'][0][None,:,None,None]+s.W[f'n{i}.c'][0][None,:,None,None]
    def share(s,x):
        kept=[]
        for i in range(6):
            x=s.conv(x,i); kept.append(x)
            if i<5: x=F.leaky_relu(s.scale(x,i),.2)
        for i in range(6):
            x=s.scale(F.relu(s.up(x,i)),6+i)
            if i<5: x=torch.cat([kept[4-i],x],1)
        w=s.W['f.w']; return torch.sigmoid(F.conv2d(F.pad(x,(3,3,3,3)),w.reshape(w.shape[0],-1,4,4),s.W['f.b'][0],dilation=2)).mean(1,keepdim=True)
    def voice(s,a):
        X=torch.stft(a,2048,512,window=s.w2,center=True,pad_mode='constant',return_complex=True)[:,:1024]; p=s.share((2*X[:1024].abs()).T.reshape(2,1,512,1024)).reshape(1024,1024).T
        y=torch.fft.irfft(torch.cat([X[:1024]*p,torch.zeros(1,1024,dtype=X.dtype)]).T,n=2048)*s.w2/1.5; return F.fold(y.T[None],(1,1024*512+1536),(1,2048),stride=(1,512))[0,0,0][1024:1024+CHUNK]
    def mm(s,x,k): return s.see(k,x,x@s.W[k+'.w' if k+'.w' in s.W else k].T)
    def look(s,x,k): w=s.W[k+'.w']; x=F.pad(x,(1,1,1,1)); return s.see(k,x,F.conv2d(x,w.reshape(w.shape[0],-1,3,3),s.W[k+'.b'][0]))
    def settle(s,x,k): m=x.mean(2,keepdim=True); v=((x-m)**2).mean(2,keepdim=True); return F.gelu((x-m)/torch.sqrt(v+1e-5)*s.W[k+'.a'][0][None,None,:,None]+s.W[k+'.c'][0][None,None,:,None])
    def back(s,k,h,H): return h@H
    def remember(s,x):
        out=[]
        for n in('r0f','r0b'):
            I=s.mm(x,n+'.x')+s.W[n+'.b'][0]; H=s.W[n+'.h'].T; h=c=torch.zeros(256); hs=[None]*STEPS
            for t in(range(STEPS) if n=='r0f' else range(STEPS-1,-1,-1)): a,b,d,e=(I[t]+s.back(n+'.h',h,H)).split(256); c=torch.sigmoid(b)*c+torch.sigmoid(a)*torch.tanh(d); h=hs[t]=torch.sigmoid(e)*torch.tanh(c)
            out.append(torch.stack(hs))
        return torch.cat(out,1)
    def gate(s,x,l):           # its second quarter is never used: nothing is remembered from one moment to the next
        out=[]
        for n in(f'r{l}f',f'r{l}b'): a,_,d,e=(s.mm(x,n+'.x')+s.W[n+'.b'][0]).split(256,1); out.append(torch.sigmoid(e)*torch.tanh(torch.sigmoid(a)*torch.tanh(d)))
        return torch.cat(out,1)
    def __call__(s,a):
        X=torch.stft(s.voice(a),512,256,window=s.w5,center=True,pad_mode='constant',return_complex=True)[:,:STEPS*3]
        x=F.relu(s.look((s.bank@(X.real**2+X.imag**2))[None,None],'e0')); y=s.look(s.settle(s.look(s.settle(x,'l1'),'e1'),'l2'),'e2')+x
        h=s.remember(s.mm(F.max_pool2d(y,(2,3))[0].permute(2,0,1).reshape(STEPS,-1),'fc')+s.W['fc.b'][0])
        return torch.log_softmax(s.mm(s.gate(s.gate(h,1),2),'out')+s.W['out.b'][0],-1)
T=load(sys.argv[1]); N=Net(T); W=dict(N.W); C=[]
for f in sorted(glob.glob(sys.argv[2]+'/*.f32')): x=np.fromfile(f,'f4'); x=x*(.28/np.sqrt((x**2).mean())); C+=[torch.tensor(x[a:a+CHUNK]) for a in range(0,len(x)-CHUNK,CHUNK//2)]
def corners():                 # the four kinds of places in a picture made twice as large, and what of the kernel lands there
    for y in(0,1):
        for z in(0,1): yield y,z,[a for a in range(5) if (a+y+1)%2==0],[a for a in range(5) if (a+z+1)%2==0]

# 1a. How much every output matters
G,S={},{}
def watch(k,x,o): o=o if o.requires_grad else o.detach().requires_grad_(); o.retain_grad(); S[k]=o; return o
N.see=watch; dice=torch.Generator().manual_seed(1)
for c in C[::7]:
    y=N(c); (-y.gather(1,torch.multinomial(y.detach().exp(),1,generator=dice)).sum()).backward()
    for k,o in S.items(): g=o.grad; g=g.transpose(0,1).reshape(g.shape[1],-1) if g.dim()==4 else g.T; G[k]=G.get(k,0)+(g.double()**2).mean(1)
    S.clear()
# 1b. How the inputs move together
H,M,n,held={},{},{},{}; pick=torch.Generator().manual_seed(2)
def add(k,X): H[k]=(H[k] if k in H else torch.zeros(X.shape[1],X.shape[1])).addmm_(X.T,X); M[k]=M.get(k,0)+X.sum(0); n[k]=n.get(k,0)+len(X)
some=lambda X:X if len(X)<=1024 else X[torch.randint(len(X),(1024,),generator=pick)]
def gather(k,x,o):
    if k not in FINE: return o
    if k[0]=='c': add(k,some(F.unfold(x,5,stride=2).transpose(1,2).reshape(-1,x.shape[1]*25)))
    elif k[0]=='d':
        b,c,h,w=x.shape; q=F.pad(x,(1,1,1,1))
        for y,z,ky,kx in corners(): add(f'{k}.{y}{z}',some(torch.stack([q[:,:,1+(y+1-a)//2:][:,:,:h,1+(z+1-e)//2:][...,:w] for a in ky for e in kx],2).permute(0,3,4,1,2).reshape(b*h*w,-1)))
    else: add(k,x)
    return o
def back(k,h,H_): held.setdefault(k,[]).append(h); return h@H_
N.see=gather; N.back=back
with torch.no_grad():
    for c in C: N(c); [add(k,torch.stack(v)) for k,v in held.items()]; held.clear()
for k in H: M[k]/=n[k]; H[k]=H[k]/n[k]-torch.outer(M[k],M[k])

# 2. Whole numbers
def rounded(w,h,col,fine,B=128):           # w: inputs by outputs
    d=h.diagonal(); o=torch.argsort(d,descending=True); A=h[o][:,o].double(); A.diagonal().add_(DAMP*d.mean()); U=torch.linalg.cholesky(torch.cholesky_inverse(torch.linalg.cholesky(A)),upper=True).float()
    row=U.diagonal()*fine; x=(w[o]/col).clone(); q=torch.zeros_like(x); R=U/U.diagonal()[:,None]
    for a in range(0,len(x),B):
        b=min(len(x),a+B); E=torch.zeros(b-a,x.shape[1])
        for i in range(a,b):
            v=x[i]/row[i]; q[i]=torch.sign(v)*torch.floor(v.abs()+.45); E[i-a]=e=x[i]-q[i]*row[i]
            if i+1<b: x[i+1:b]-=R[i,i+1:b,None]*e[None]
        if b<len(x): x[b:]-=R[a:b,b:].T@E
    Q,S=torch.empty_like(q),torch.empty(len(x)); Q[o]=q; S[o]=row; return Q,S
new,bias={},{}
for k,fine in FINE.items():
    name=k if k in W else k+'.w'; w=W[name]; g=G[k.replace('.h','.x')].float(); col=(PLACES.get(k,STEPS)*(g+.02*g.mean()))**-.5
    if k[:2] in('r1','r2'): col[256:512]=1e9
    if k[0]=='d':
        q=torch.zeros_like(w); s=torch.zeros(w.shape[1]); mean=torch.zeros(w.shape[1])
        for y,z,ky,kx in corners(): i=torch.tensor([c*25+a*5+e for c in range(w.shape[1]//25) for a in ky for e in kx]); Q,s[i]=rounded(w[:,i].T,H[f'{k}.{y}{z}'],col,fine); q[:,i]=Q.T; mean[i]=M[f'{k}.{y}{z}']/4
    else: Q,s=rounded(w.T,H[k],col,fine); q=Q.T; mean=M[k]
    q=q.clamp(-32000,32000); new[name]=coded(q.numpy(),col.numpy(),s.numpy()); b=k.split('.')[0]+'.b'; bias[b]=bias.get(b,W[b])+((w-q*col[:,None]*s[None])@mean)[None]

# 3. As few bits as possible. The narrowest last: the reader looks two rows ahead
packed=lambda k:k in new or k in SHARE
T.sort(key=lambda t:(packed(t[0]),-t[1].shape[1])); body=[]; head=b'LBW2'+struct.pack('<I',len(T)); at=-(-(8+sum(18+len(k) for k,_ in T))//16)*16
for k,v in T:
    if k in new: b=new[k]
    elif k in SHARE: s=np.maximum(np.sqrt((v.astype(np.float64)**2).mean(1)),1e-9)*SHARE[k]; b=coded(np.round(v/s[:,None]).astype(np.int16),s)
    else: b=(bias[k].numpy() if k in bias else v).astype('<f4').tobytes()
    head+=struct.pack('<B',len(k))+k.encode()+struct.pack('<BIIQ',packed(k),*v.shape,at); b+=b'\0'*(-len(b)%16); body.append(b); at+=len(b)
open(sys.argv[3],'wb').write(head+b'\0'*(-len(head)%16)+b''.join(body)+b'\0'*(T[-1][1].shape[1]*4))
