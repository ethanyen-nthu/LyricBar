import torch,numpy as np,base64,json
from train import Net
from align import *
sd=torch.load('full.pt'); order=['c1','c2','c3','p']+[f'{a}.{i}' for i in range(4) for a in ('dw','pw')]+['o']
buf=[];scales=[]
for n in order:
    for k in ('weight','bias'):
        w=sd[f'{n}.{k}'].numpy().ravel(); s=float(np.abs(w).max()/32767); q=np.round(w/s).astype('<i2'); buf.append(q); scales.append(s); sd[f'{n}.{k}']=torch.tensor((q*np.float32(s)).reshape(sd[f'{n}.{k}'].shape))
b=base64.b64encode(np.concatenate(buf).tobytes()).decode(); print(len(b),sum(len(x) for x in buf))
json.dump({'b':b,'s':scales},open('model.json','w'))
net=Net(); net.load_state_dict(sd); net.eval()
# a made-up power grid, the same in the Swift test
T=300; t=np.arange(T); P=np.zeros((48,T))
for m in range(48): P[m]=1e-5*(1.2+np.sin(.13*t*(1+m%5)+m))*(1+20*((t//75)%2)*((m%7)==3))*np.exp(-m/20)
print('ref out',[round(float(x),4) for x in singing(net,P,0.0142)[[0,5,20,45,60,90,120,149]]], len(singing(net,P,0.0142)))
# sound to features: two tones
import feat
x=(0.3*np.sin(2*np.pi*440*np.arange(48000)/48000)+0.1*np.sin(2*np.pi*3000*np.arange(48000)/48000)).astype(np.float32)
s=torch.stft(torch.tensor(x),2048,960,window=torch.hann_window(2048),center=False,return_complex=True).abs()**2/(torch.hann_window(2048).sum()**2)
M=(feat.bank()@s).numpy(); print('mel frame 10', [(i,float('%.4g'%M[i,10])) for i in np.argsort(-M[:,10])[:6]])
st=[10,14,18,25,29,33,50,54]; tx=["paper boats are leaving now","seven lanterns on the hill","nobody told the river","carry all my letters home","winter kitchens smell of rain","open every window wide","copper bells are ringing low","follow me across the bridge"]
tp=template(st,tx); print('units',[units(x) for x in tx],'tpl sum %.3f'%tp.sum(),len(tp))
p=np.zeros(1700); src=template([a+2.4 for a in st],tx)[:1700]; p[:len(src)]=src; h=np.zeros(1700,bool); h[100:1650]=1
l,r=match(p,h,tp,-300,300); print('match',feats(l,r,h.sum()/25))
