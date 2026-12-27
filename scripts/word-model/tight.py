# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Makes the file of the two small networks smaller (13.6 MB to 8.2) without harm to what they hear: tight.py <written by export.py> <out>
# Every row becomes whole multiples of a share of its own size. The shares were found by rounding one table at a time and seeing how much the
# answer changed on seven songs: the large tables hardly mind, the small ones do. On 32 songs 92.7% of the words came within 0.3 s, with the
# larger file 92.8% (one hearing, lines made worse on purpose).
import sys,struct,numpy as np
from coded import coded
SHARE={"c0.w":0.02,"c1.w":0.02,"c2.w":0.02,"c3.w":0.0238,"c4.w":0.0985,"c5.w":0.3,"d0.w":0.204,"d1.w":0.101,"d2.w":0.039,"d3.w":0.02,"d4.w":0.02,"d5.w":0.02,"e1.w":0.02,"e2.w":0.02,"fc.w":0.0511,"out.w":0.0304,"r0b.h":0.0661,"r0b.x":0.0731,"r0f.h":0.0431,"r0f.x":0.052,"r1b.x":0.244,"r1f.x":0.229,"r2b.x":0.334,"r2f.x":0.342}
d=open(sys.argv[1],'rb').read(); assert d[:4]==b'LBW1'; n,at,T=struct.unpack('<I',d[4:8])[0],8,[]
for _ in range(n):
    l=d[at]; k=d[at+1:at+1+l].decode(); small,r,c=struct.unpack('<BII',d[at+1+l:at+10+l]); at+=10+l
    if small: s=np.frombuffer(d,'<f4',r,at); v=np.frombuffer(d,np.int8,r*c,at+4*r).reshape(r,c)*s[:,None]; at+=4*r+r*c
    else: v=np.frombuffer(d,'<f4',r*c,at).reshape(r,c); at+=4*r*c
    T.append((k,v))
T.sort(key=lambda t:(t[0] in SHARE,-t[1].shape[1])); body=[]; head=b'LBW2'+struct.pack('<I',n)       # the narrowest last: the reader looks two rows ahead
at=-(-(8+sum(18+len(k) for k,_ in T))//16)*16
for k,v in T:
    if k in SHARE: s=np.maximum(np.sqrt((v.astype(np.float64)**2).mean(1)),1e-9)*SHARE[k]; b=coded(np.round(v/s[:,None]).astype(np.int16),s)
    else: b=v.astype('<f4').tobytes()
    head+=struct.pack('<B',len(k))+k.encode()+struct.pack('<BIIQ',k in SHARE,*v.shape,at); b+=b'\0'*(-len(b)%16); body.append(b); at+=len(b)
open(sys.argv[2],'wb').write(head+b'\0'*(-len(head)%16)+b''.join(body)+b'\0'*(T[-1][1].shape[1]*4))
