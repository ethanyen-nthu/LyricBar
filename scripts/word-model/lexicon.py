# words whose rough letter rules are wrong, with their sounds from espeak-ng
# SPDX-License-Identifier: GPL-3.0-only
import sys,re
import rules as g2p
from wordfreq import top_n_list
from align import phones
out=[];tot=0
for lang,code,n in(('English','en',12000),('French','fr',9000),('German','de',9000),('Spanish','es',5000)):
    ws=[w for w in top_n_list(code,n) if re.fullmatch(r"[^\W\d_]+(?:['’][^\W\d_]+)*",w)]; ph=phones(ws,lang); keep=[]
    for w,p in zip(ws,ph):
        q=[x for i,x in enumerate(p) if i==0 or x!=p[i-1]]
        if q!=g2p.rules(w,lang) and 0<len(q)<60: keep.append((w.replace('’',"'"),q))
    print(lang,len(ws),'kept',len(keep)); out.append((code,keep))
s=''
for code,keep in out:
    s+='#'+code+'\n'+''.join(w+' '+''.join(chr(40+x) for x in q)+'\n' for w,q in sorted(keep))
open(sys.argv[1],'w').write(s); import gzip; print(len(s.encode()),len(gzip.compress(s.encode())))
