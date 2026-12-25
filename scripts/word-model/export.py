# SPDX-License-Identifier: GPL-3.0-only
# Packs the two networks (8-bit weights) into the file the app reads: export.py <spleeter 2stems folder> <aligner checkpoint> <out>
import sys,struct,numpy as np,torch,tensorflow as tf
r=tf.train.load_checkpoint(sys.argv[1]+'/model'); T=[]
n=lambda b,i:b if i==0 else f'{b}_{i}'
g=lambda k:r.get_tensor(k).astype(np.float32)
def put(name,a,small=False): T.append((name,np.ascontiguousarray(a,dtype=np.float32),small))
for i in range(6):
    k=g(n('conv2d',i)+'/kernel').transpose(3,2,0,1)
    if i==0: k=k.sum(1,keepdims=True)            # both channels hold the same sound
    put(f'c{i}.w',k.reshape(k.shape[0],-1),True); put(f'c{i}.b',g(n('conv2d',i)+'/bias'))
for i in range(12):
    q=n('batch_normalization',i); a=g(q+'/gamma')/np.sqrt(g(q+'/moving_variance')+1e-3)
    put(f'n{i}.a',a); put(f'n{i}.c',g(q+'/beta')-g(q+'/moving_mean')*a)
for i in range(6):
    k=g(n('conv2d_transpose',i)+'/kernel').transpose(2,3,0,1)   # out, in, y, x
    put(f'd{i}.w',k.reshape(k.shape[0],-1),True); put(f'd{i}.b',g(n('conv2d_transpose',i)+'/bias'))
k=g('conv2d_6/kernel').transpose(3,2,0,1); put('f.w',k.reshape(2,-1)); put('f.b',g('conv2d_6/bias'))
s={k:v.numpy() for k,v in torch.load(sys.argv[2],map_location='cpu',weights_only=True)['model_state_dict'].items()}
for a,b in(('e0','cnn_layers.0'),('e1','rescnn_layers.0.cnn1'),('e2','rescnn_layers.0.cnn2'),('fc','fully_connected'),('out','classifier.0')):
    w=s[b+'.weight']; put(a+'.w',w.reshape(w.shape[0],-1),True); put(a+'.b',s[b+'.bias'])
for i in(1,2): put(f'l{i}.a',s[f'rescnn_layers.0.layer_norm{i}.layer_norm.weight']); put(f'l{i}.c',s[f'rescnn_layers.0.layer_norm{i}.layer_norm.bias'])
for i in range(3):
    for d,e in(('f',''),('b','_reverse')):
        q=f'bilstm.{i}.BiLSTM.'
        put(f'r{i}{d}.x',s[q+'weight_ih_l0'+e],True); 
        if i==0: put(f'r{i}{d}.h',s[q+'weight_hh_l0'+e],True)   # the later layers see one moment at a time
        put(f'r{i}{d}.b',s[q+'bias_ih_l0'+e]+s[q+'bias_hh_l0'+e])
with open(sys.argv[3],'wb') as f:
    f.write(b'LBW1'+struct.pack('<I',len(T)))
    for name,a,small in T:
        a2=a.reshape(a.shape[0],-1) if a.ndim>1 else a.reshape(1,-1)
        f.write(struct.pack('<B',len(name))+name.encode()+struct.pack('<BII',int(small),*a2.shape))
        if small:
            sc=np.maximum(np.abs(a2).max(1),1e-9)/127; f.write(sc.astype('<f4').tobytes()+np.round(a2/sc[:,None]).astype(np.int8).tobytes())
        else: f.write(a2.astype('<f4').tobytes())
print(len(T),'tensors',sum(a.size for _,a,_ in T),'numbers')
