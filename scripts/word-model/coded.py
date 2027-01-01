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
def steps(x): return np.round((np.log2(np.clip(np.asarray(x,np.float64),2.**-24,127.))+24)*2048).astype('<u2').tobytes()       # a step to within 0.02 %
def coded(q,row,col=None):
    """A table of whole numbers with a step for every row and, unless it is left out, every column, as `PackedTable` reads it"""
    q=np.ascontiguousarray(q,np.int16); R,C=q.shape; s=np.where(np.abs(q)>126,127,q)+127; p=lambda a:a.ctypes.data_as(ctypes.c_void_p); per=max(1,65536//C); small=None; room=np.zeros(per*C*4+4096,np.uint8)
    def groups(busy,K):       # those about as busy as each other share their odds
        kind=np.zeros(len(busy),np.uint8)
        for k,g in enumerate(np.array_split(np.argsort(busy),K)): kind[g]=k
        return kind
    a=np.abs(q.astype(np.float64)); most=max(1,R*C//4096)
    def rough(both,n):           # how long it gets, nearly
        c=np.bincount((both.astype(np.int64)*256+s).reshape(-1),minlength=n*256).reshape(n,256).astype(np.float64); t=c.sum(1,keepdims=True); return -(c*np.log2(np.maximum(c,1)/np.maximum(t,1))).sum()+14*(c>1).sum()
    choice=min(((rough(groups(a.mean(1),K)[:,None].astype(int)*J+groups((a/(a.mean(1)+1e-3)[:,None]).mean(0),J)[None],K*J),K,J) for K in(1,2,4,8,16) for J in(1,3,6,12) if K*J<=min(most,192)))
    for K,J in(choice[1:],):
            kind=groups(a.mean(1),K); column=groups((a/(a.mean(1)+1e-3)[:,None]).mean(0),J); both=(kind[:,None].astype(int)*J+column[None]); O=[best(np.bincount(s[both==k],minlength=256)) for k in range(K*J)]; t=b''.join(map(written,O)); f=np.concatenate(O); B=[]; at=[0]
            for z0 in range(0,R,per):
                z1=min(R,z0+per); w=L.block(p(q[z0:z1]),ctypes.c_long(z1-z0),ctypes.c_long(C),p(kind[z0:z1].copy()),p(column),ctypes.c_long(J),p(f),p(room),ctypes.c_long(len(room))); assert w>=0; B.append(room[:32+w*2].tobytes()+b'\0'*(-w*2%4)); at.append(at[-1]+len(B[-1]))
            # The last number: whether there are column steps, then that steps are written short, then how many kinds of columns.
            say=steps(row)+(b'' if col is None else steps(col)); say+=b'\0'*(-len(say)%4); k=kind.tobytes()+column.tobytes(); head=struct.pack('<4I',per,len(B),K,(col is None)|2|J<<8)+say+k+b'\0'*(-len(k)%4)+t+b'\0'*(-len(t)%4)
            out=head+(np.array(at)+len(head)+4*len(at)).astype('<u4').tobytes()+b''.join(B)
            if small is None or len(out)<len(small): small=out
    return small
