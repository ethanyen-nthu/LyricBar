# SPDX-License-Identifier: GPL-3.0-only
# phones by simple letter rules only (what an app could do with no dictionary), to see how much exact phones matter
import re,unicodedata
from align import I
def rules(w,lang):
    s=w.lower().replace('’',"'"); out=[]
    multi={'English':[('tion',['ʃ','ə','n']),('igh',['aɪ']),('th',['θ']),('sh',['ʃ']),('ch',['tʃ']),('ph',['f']),('wh',['w']),('ck',['k']),('ng',['ŋ']),('qu',['k','w']),('ee',['iː']),('ea',['iː']),('oo',['uː']),('ou',['aʊ']),('ow',['oʊ']),('ai',['eɪ']),('ay',['eɪ']),('oa',['oʊ']),('oi',['ɔ','ɪ']),('oy',['ɔ','ɪ']),('er',['ɚ']),('ar',['ɑːɹ']),('or',['ɔː','ɹ']),('ir',['ɜː']),('ur',['ɜː'])],
     'French':[('eau',['o']),('ou',['u']),('oi',['w','a']),('ai',['ɛ']),('au',['o']),('eu',['ə']),('on',['ɔ̃']),('an',['ɑ̃']),('en',['ɑ̃']),('in',['ɛ̃']),('ch',['ʃ']),('qu',['k']),('gn',['ɲ']),('ph',['f']),('é',['e']),('è',['ɛ']),('ê',['ɛ']),('ç',['s'])],
     'German':[('sch',['ʃ']),('ch',['ç']),('ei',['aɪ']),('ie',['iː']),('eu',['ɔ','ø']),('äu',['ɔ']),('au',['aʊ']),('ß',['s']),('ü',['y']),('ö',['ə']),('ä',['ɛ']),('z',['ts']),('w',['v']),('v',['f']),('ng',['ŋ'])],
     'Spanish':[('ch',['tʃ']),('ll',['ʝ']),('qu',['k']),('ñ',['ɲ']),('rr',['r']),('j',['x']),('v',['β']),('z',['θ']),('h',[])]}[lang]
    one={'English':dict(a='æ',b='b',c='k',d='d',e='ɛ',f='f',g='ɡ',h='h',i='ɪ',j='dʒ',k='k',l='l',m='m',n='n',o='ɑː',p='p',q='k',r='ɹ',s='s',t='t',u='ʌ',v='v',w='w',y='i',z='z')}.get(lang,dict(a='a',b='b',c='k',d='d',e='e' if lang!='French' else 'ə',f='f',g='ɡ',h='h',i='i',j='j' if lang=='German' else 'ʒ',k='k',l='l',m='m',n='n',o='o',p='p',q='k',r={'French':'ʁ','German':'ɾ'}.get(lang,'ɾ'),s='s',t='t',u='u' if lang!='French' else 'y',v='v',w='w',y='i',z='z'))
    if lang=='English' and len(s)>3 and s.endswith('e'): s=s[:-1]
    if lang=='French': s=re.sub(r"(es|e|s|t|x|d|ent)$",'',s) or s
    if lang=='German' and 'z'!=s: pass
    i=0
    while i<len(s):
        for k,v in multi:
            if s.startswith(k,i): out+=v; i+=len(k); break
        else:
            c=s[i]; i+=1
            if c in one: out.append(one[c])
            else:
                b=unicodedata.normalize('NFD',c)[0]
                if b in one: out.append(one[b])
    r=[I[p] for p in out if p in I]
    return [x for j,x in enumerate(r) if j==0 or x!=r[j-1]] or [I['ə']]
