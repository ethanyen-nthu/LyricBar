# SPDX-License-Identifier: GPL-3.0-only
# Packs the large network (Omnilingual ASR 300M CTC by Meta, Apache License 2.0, as converted by the sherpa-onnx project) into the
# file `SpeechNet` reads, four bits for a number: big.py <folder with model.int8.onnx and tokens.txt> <out> [bits]
import sys,struct,numpy as np,onnx
from onnx import numpy_helper as nh
src,out=sys.argv[1],sys.argv[2]; bits=int(sys.argv[3]) if len(sys.argv)>3 else 4
g=onnx.load(src+'/model.int8.onnx').graph; I={i.name:nh.to_array(i) for i in g.initializer}; T=[]
def packed(x,bits):
    """Groups of 32 numbers: a 16-bit step for each, then the numbers as multiples of it."""
    x=np.ascontiguousarray(x,np.float32).reshape(-1,32); n=1<<(bits-1); S=[]; Q=[]
    for a in range(0,len(x),1<<18):
        p=x[a:a+(1<<18)]; m=np.take_along_axis(p,np.abs(p).argmax(1)[:,None],1)/-n; best=None
        for k in((1,.95,.9,.85,.8) if bits==4 else (n/(n-1),)):
            d=(m*k).astype(np.float16).astype(np.float32); r=np.clip(np.round(p/np.where(d==0,1,d)),-n,n-1); e=((r*d-p)**2).sum(1,keepdims=True)
            if best is None: best=[e,r,d]
            else: w=e<best[0]; best=[np.where(w,e,best[0]),np.where(w,r,best[1]),np.where(w,d,best[2])]
        S.append(best[2].astype('<f2')); r=best[1].astype(np.int8); Q.append(((r[:,:16]+8)|((r[:,16:]+8)<<4)).astype(np.uint8) if bits==4 else r)
    return b''.join(s.tobytes() for s in S)+b''.join(q.tobytes() for q in Q)
def put(name,a,kind=0):
    a=np.asarray(a,np.float32); a=a.reshape(1,-1) if a.ndim<2 else a.reshape(a.shape[0],-1)
    T.append((name,kind,a.shape,a.astype('<f4').tobytes() if kind==0 else packed(a,8 if kind==1 else 4)))
name_of=lambda n:n.name.split('/model/')[1].replace('/MatMul_quant','').replace('encoder/','').replace('/','.')
for n in g.node:
    if n.op_type=='MatMulInteger':
        b=n.input[1][:-10]; w=(I[n.input[1]].astype(np.float32)-I[b+'_zero_point'].reshape(-1)[0])*I[b+'_scale'].reshape(-1)[0]; put(name_of(n)+'.w',w,2 if bits==4 else 1)
    if 'feature_extractor' in n.name and 'layer_norm' in n.name:
        k='conv'+n.name.split('layers.')[1][0]+'.ln'
        if n.op_type=='Mul': put(k+'.lw',I[n.input[1]].reshape(-1))
        if n.op_type=='Add' and n.name.endswith('Add_1'): put(k+'.b',I[n.input[1]].reshape(-1))
    if n.op_type=='Conv':
        w=I[n.input[1]].astype(np.float32)          # out, in, places
        if 'pos_encoder' in n.name: put('pos.w',w.reshape(16,64,64,128).transpose(0,3,2,1).reshape(-1,64),1); put('pos.b',I[n.input[2]])
        else: k='conv'+n.name.split('layers.')[1][0]; put(k+'.w',w.transpose(2,1,0).reshape(-1,w.shape[0]),0 if w.shape[1]==1 else 1); put(k+'.b',I[n.input[2]])
for k,v in I.items():
    if k.startswith('model.') and 'conv' not in k: put(k.replace('model.encoder.','').replace('model.encoder_frontend.','').replace('model.','').replace('.weight','.lw').replace('.bias','.b'),v)
rows=[l.rsplit(' ',1) for l in open(src+'/tokens.txt',encoding='utf8').read().split('\n') if ' ' in l]; names=['']*(1+max(int(r[1]) for r in rows))
for a,b in rows: names[int(b)]=a if a.strip() else ('_gap' if int(b)==4 else '')
text='\n'.join(names).encode(); T.append(('letters',3,(1,len(text)),text))
at=8+sum(1+len(n.encode())+1+4+4+8 for n,*_ in T); at=-(-at//16)*16; head=b'LBB1'+struct.pack('<I',len(T)); body=[]
for name,kind,shape,b in T:
    head+=struct.pack('<B',len(name.encode()))+name.encode()+struct.pack('<BIIQ',kind,*shape,at); b+=b'\0'*(-len(b)%16); body.append(b); at+=len(b)
head+=b'\0'*(-len(head)%16)
with open(out,'wb') as f: f.write(head); [f.write(b) for b in body]
print(len(T),'tables,',at/1e6,'MB')
