# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Writes tables of whole numbers in as few bits as their odds allow, for small.py and tight.py. Needs: gcc -O2 -shared -fPIC -o rans.so rans.c
import os,struct,ctypes,numpy as np
L=ctypes.CDLL(os.environ.get('RANS',os.path.dirname(os.path.abspath(__file__))+'/rans.so')); L.block.restype=ctypes.c_long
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
def coded(q,row,col=None):
    """A table of whole numbers with a step for every row and, unless it is left out, every column, as `PackedTable` reads it"""
    q=np.ascontiguousarray(q,np.int16); R,C=q.shape; s=np.where(np.abs(q)>126,127,q)+127; K=min(16,max(1,R*C//16384)); kind=np.zeros(R,np.uint8); p=lambda a:a.ctypes.data_as(ctypes.c_void_p)
    for k,g in enumerate(np.array_split(np.argsort(np.abs(q).mean(1)),K)): kind[g]=k       # rows about as busy as each other share their odds
    O=[best(np.bincount(s[kind==k].reshape(-1),minlength=256)) for k in range(K)]; f=np.concatenate(O); per=max(1,65536//C); B=[]; at=[0]; room=np.zeros(per*C*4+4096,np.uint8)
    for a in range(0,R,per):
        z=min(R,a+per); w=L.block(p(q[a:z]),ctypes.c_long(z-a),ctypes.c_long(C),p(kind[a:z].copy()),p(f),p(room),ctypes.c_long(len(room))); assert w>=0; B.append(room[:32+w*2].tobytes()+b'\0'*(-w*2%4)); at.append(at[-1]+len(B[-1]))
    t=b''.join(map(written,O)); head=struct.pack('<4I',per,len(B),K,col is None)+np.asarray(row,'<f4').tobytes()+(b'' if col is None else np.asarray(col,'<f4').tobytes())+kind.tobytes()+b'\0'*(-R%4)+t+b'\0'*(-len(t)%4)
    return head+(np.array(at)+len(head)+4*len(at)).astype('<u4').tobytes()+b''.join(B)
