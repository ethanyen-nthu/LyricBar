# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Makes the packed large network (big.py, four bits a number) less than half as big, with the least harm to what it hears:
#   gcc -O2 -shared -fPIC -o rans.so rans.c
#   small.py <folder with model.int8.onnx> <packed by big.py> <voices.npy> <out>
# voices.npy: rows of 24 seconds of sung voice (16 kHz, taken out of songs as the app does), none from the songs it is tested on.
# 1. How much every table's inputs move together and how much its outputs matter is measured on the voices.
# 2. Every number becomes a whole multiple of a step. The step is fine where it matters. What rounding leaves over is carried on to
#    the inputs still to come, which make up for it (GPTQ, Frantar et al. 2022).
# 3. The whole numbers, mostly -1, 0 and 1, are written in as few bits as their odds allow (rANS).
import sys,os,struct,ctypes,numpy as np,torch,onnx,torch.nn.functional as F
from onnx import numpy_helper as nh
src,old,voices,out=sys.argv[1:5]; HERE=os.path.dirname(os.path.abspath(__file__)); L=ctypes.CDLL(os.environ.get('RANS',HERE+'/rans.so')); L.block.restype=ctypes.c_long
FINE,FRONT=float(os.environ.get('FINE','.0036')),.0002      # larger steps make a smaller file

# The network, written out plainly
def load():
    g=onnx.load(src+'/model.int8.onnx').graph; I={i.name:nh.to_array(i) for i in g.initializer}; W={}
    for n in g.node:
        if n.op_type=='MatMulInteger':
            k=n.name.split('/model/')[1].replace('/MatMul_quant','').replace('encoder/','').replace('/','.'); b=n.input[1][:-10]
            W[k+'.w']=(I[n.input[1]].astype(np.float32)-int(I[b+'_zero_point'].reshape(-1)[0]))*float(I[b+'_scale'].reshape(-1)[0])
        for op,end,t in(('Mul','','w'),('Add','layer_norm/Add_1','b')):
            if n.op_type==op and 'feature_extractor' in n.name and 'layer_norm' in n.name and n.name.endswith(end): W[f"conv{n.name.split('layers.')[1][0]}.ln.{t}"]=I[n.input[1]].reshape(-1)
        if n.op_type=='Conv': k='pos' if 'pos_encoder' in n.name else 'conv'+n.name.split('layers.')[1][0]; W[k+'.w']=I[n.input[1]]; W[k+'.b']=I[n.input[2]]
    for k,v in I.items():
        if k.startswith('model.') and 'conv' not in k: W[k.replace('model.encoder.','').replace('model.encoder_frontend.','').replace('model.','').replace('.weight','.lw').replace('.bias','.b')]=v
    return {k:torch.tensor(np.array(v,np.float32)) for k,v in W.items()}
class Net:
    see=staticmethod(lambda k,x,o:o)
    def __init__(s): s.W=load()
    def ln(s,x,k,w='.lw'): return F.layer_norm(x,x.shape[-1:],s.W[k+w],s.W[k+'.b'])
    def mm(s,h,k): return s.see(k,h,h@s.W[k+'.w'])+s.W[k+'.b']
    def cv(s,x,k,**a): return s.see(k,x,F.conv1d(x,s.W[k+'.w'],s.W[k+'.b'],**a))
    def __call__(s,x):
        x=x[None,None]
        for i,(k,st) in enumerate([(10,5)]+[(3,2)]*4+[(2,2)]*2): x=F.gelu(s.ln(s.cv(x,f'conv{i}',stride=st).transpose(1,2),f'conv{i}.ln','.w')).transpose(1,2)
        x=s.mm(s.ln(x.transpose(1,2),'post_extract_layer_norm'),'model_dim_proj'); x=x+F.gelu(s.cv(x.transpose(1,2),'pos',padding=64,groups=16)[:,:,:-1]).transpose(1,2)
        for l in range(24):
            p=f'layers.{l}.'; h=s.ln(x,p+'self_attn_layer_norm'); q,k,v=[s.mm(h,p+f'self_attn.{c}_proj')[0].reshape(-1,16,64).transpose(0,1) for c in 'qkv']
            x=x+s.mm(F.scaled_dot_product_attention(q,k,v).transpose(0,1).reshape(1,-1,1024),p+'self_attn.output_proj'); x=x+s.mm(F.gelu(s.mm(s.ln(x,p+'ffn_layer_norm'),p+'ffn.inner_proj')),p+'ffn.output_proj')
        return s.mm(s.ln(x,'layer_norm'),'final_proj')
N=Net(); W=N.W; V=np.load(voices).astype(np.float32); share=lambda k:k.replace('k_proj','q_proj').replace('v_proj','q_proj')

# 1a. How much the answer changes when an output does, and how strong every input is
A,G,seen={},{},{}
def watch(k,x,o):
    o=o if o.requires_grad else o.detach().requires_grad_(); o.retain_grad(); seen[k]=(x.detach(),o); return o
N.see=watch; dice=torch.Generator().manual_seed(1); P=V.reshape(-1,128000)[::2]
for c in P:
    y=torch.log_softmax(N(torch.tensor((c-c.mean())/(c.std()+1e-7)))[0],-1); (-y.gather(1,torch.multinomial(y.detach().exp(),1,generator=dice)).sum()).backward()
    for k,(x,o) in seen.items():
        g=o.grad
        if k=='pos' or k.startswith('conv'): x,g=x.transpose(1,2),g.transpose(1,2)
        A[k]=A.get(k,0)+(x**2).reshape(-1,x.shape[-1]).mean(0)/len(P); G[k]=G.get(k,0)+(g**2).reshape(-1,g.shape[-1]).mean(0)/len(P)
    seen.clear()
# 1b. How the inputs move together
H,M,n={},{},{}
def gather(k,x,o):
    if share(k)==k and k!='pos' and not k.startswith('conv'): x=x.reshape(-1,x.shape[-1]); H[k]=(H[k] if k in H else torch.zeros(x.shape[1],x.shape[1])).addmm_(x.T,x); M[k]=M.get(k,0)+x.sum(0); n[k]=n.get(k,0)+len(x)
    return o
N.see=gather
with torch.no_grad():
    for c in V: N(torch.tensor((c-c.mean())/(c.std()+1e-7)))
for k in H: M[k]/=n[k]; H[k]=H[k]/n[k]-torch.outer(M[k],M[k])

# 2. Whole numbers
kept={}
def order(k):
    k=share(k)
    if k not in kept:
        kept.clear(); d=H[k].diagonal(); o=torch.argsort(d,descending=True); h=H[k][o][:,o].double(); h.diagonal().add_(.05*d.mean())
        kept[k]=(o,torch.linalg.cholesky(torch.cholesky_inverse(torch.linalg.cholesky(h)),upper=True).float())
    return kept[k]
def rounded(k,w,B=128):
    o,U=order(k); g=G[k]; gm=g.mean(); row=FINE*float(gm)**-.12*U.diagonal(); col=(g/gm+.02)**-.15; x=(w[o]/col).clone(); q=torch.zeros_like(x); R=U/U.diagonal()[:,None]
    for a in range(0,len(x),B):
        b=min(len(x),a+B); E=torch.zeros(b-a,x.shape[1])
        for i in range(a,b):
            v=x[i]/row[i]; q[i]=torch.sign(v)*torch.floor(v.abs()+.44); E[i-a]=e=x[i]-q[i]*row[i]
            if i+1<b: x[i+1:b]-=R[i,i+1:b,None]*e[None]
        if b<len(x): x[b:]-=R[a:b,b:].T@E
    Q,S=torch.empty_like(q),torch.empty(len(x)); Q[o]=q; S[o]=row; return Q,S,col,(w-Q*S[:,None]*col[None]).T@M[share(k)]       # the last goes into the bias
def front(k,w):           # as SpeechNet wants these: place, input, output
    a,g=A[k],G[k]; a=a+.02*a.mean(); g=g+.02*g.mean()
    if k=='pos': v=w.reshape(16,64,64,128).permute(0,3,2,1).reshape(-1,64); row=((a.reshape(16,1,64)*g.reshape(16,64).mean(1)[:,None,None]).expand(16,128,64).reshape(-1))**-.25*FRONT; col=torch.ones(64)
    else: v=w.permute(2,1,0).reshape(-1,w.shape[0]); row=a.repeat(w.shape[2])**-.25*FRONT; col=g**-.25
    return torch.round(v/(row[:,None]*col[None])),row,col

# 3. As few bits as possible
@np.errstate(all='ignore')
def odds(count,whole=4096):
    c=count.astype(np.float64); have=c>0; f=np.where(have,np.maximum(1,np.round(c/c.sum()*whole)),0)
    while f.sum()!=whole: d=np.sign(whole-f.sum()); f[np.where(have&((d>0)|(f>1)),c*np.log2((f+d)/np.maximum(f,1)),-np.inf).argmax()]+=d       # where it costs least
    return f.astype(np.uint16)
def best(count):          # rare numbers are written out after a mark (254) when that is cheaper than odds of their own
    small=None; far=np.abs(np.arange(256)-127)
    for t in(1,2,3,4,6,8,11,15,20,28,40,60,90,126):
        c=count.copy(); c[254]=0; c[far>t]=0; c[254]=count.sum()-c.sum(); o=odds(c)
        cost=-(c[c>0]*np.log2(o[c>0]/4096)).sum()+16*c[254]+16*(c>0).sum()
        if small is None or cost<small[0]: small=(cost,o)
    return small[1]
def written(o): i=np.nonzero(o[:254])[0]; a,z=(i[0],i[-1]+1) if len(i) else (127,127); return np.r_[a,z-a,o[254],o[a:z]].astype('<u2').tobytes()
def coded(q,row,col):
    q=np.ascontiguousarray(q,np.int16); R,C=q.shape; s=np.where(np.abs(q)>126,127,q)+127; K=min(16,max(1,R*C//16384)); kind=np.zeros(R,np.uint8); p=lambda a:a.ctypes.data_as(ctypes.c_void_p)
    for k,g in enumerate(np.array_split(np.argsort(np.abs(q).mean(1)),K)): kind[g]=k       # rows about as busy as each other share their odds
    O=[best(np.bincount(s[kind==k].reshape(-1),minlength=256)) for k in range(K)]; f=np.concatenate(O); per=max(1,65536//C); B=[]; at=[0]; room=np.zeros(per*C*4+4096,np.uint8)
    for a in range(0,R,per):
        z=min(R,a+per); w=L.block(p(q[a:z]),ctypes.c_long(z-a),ctypes.c_long(C),p(kind[a:z].copy()),p(f),p(room),ctypes.c_long(len(room))); assert w>=0; B.append(room[:32+w*2].tobytes()+b'\0'*(-w*2%4)); at.append(at[-1]+len(B[-1]))
    t=b''.join(map(written,O)); head=struct.pack('<4I',per,len(B),K,0)+np.asarray(row,'<f4').tobytes()+np.asarray(col,'<f4').tobytes()+kind.tobytes()+b'\0'*(-R%4)+t+b'\0'*(-len(t)%4)
    return head+(np.array(at)+len(head)+4*len(at)).astype('<u4').tobytes()+b''.join(B)
new,bias={},{}
for k in sorted(H.keys()|{k for k in G if share(k) in H},key=share): q,r,c,b=rounded(k,W[k+'.w']); new[k+'.w']=coded(q.numpy(),r,c); bias[k+'.b']=(W[k+'.b']+b).numpy()
for k in ['pos']+[f'conv{i}' for i in range(1,7)]: q,r,c=front(k,W[k+'.w']); new[k+'.w']=coded(q.numpy(),r,c)

# The same file as before, with these tables in place of the old ones
d=open(old,'rb').read(); count,at,T=struct.unpack('<I',d[4:8])[0],8,[]
for _ in range(count):
    l=d[at]; k=d[at+1:at+1+l].decode(); kind,r,c,p=struct.unpack('<BIIQ',d[at+1+l:at+18+l]); at+=18+l
    T.append((k,4,r,c,new[k]) if k in new else (k,kind,r,c,bias[k].astype('<f4').tobytes() if k in bias else d[p:p+int(r*c*{0:4,1:34/32,2:18/32,3:1}[kind])]))
at=-(-(8+sum(18+len(t[0].encode()) for t in T))//16)*16; head=b'LBB1'+struct.pack('<I',len(T)); body=[]
for k,kind,r,c,b in T: head+=struct.pack('<B',len(k.encode()))+k.encode()+struct.pack('<BIIQ',kind,r,c,at); b+=b'\0'*(-len(b)%16); body.append(b); at+=len(b)
open(out,'wb').write(head+b'\0'*(-len(head)%16)+b''.join(body)+b'\0'*65536)       # room for a reader that looks ahead
print(os.path.getsize(out)/1e6,'MB')
