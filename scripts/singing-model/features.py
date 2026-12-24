import numpy as np,torch,subprocess,glob,os,sys
torch.set_num_threads(2)
SR=48000;N=2048;H=960;B=48
def bank(sr=SR,n=N):
    mel=lambda f:2595*np.log10(1+f/700); inv=lambda m:700*(10**(m/2595)-1)
    e=inv(np.linspace(mel(100),mel(8000),B+2)); f=np.arange(n//2+1)*sr/n
    W=np.zeros((B,len(f)))
    for b in range(B):
        a,c,d=e[b],e[b+1],e[b+2]; W[b]=np.maximum(0,np.minimum((f-a)/(c-a),(d-f)/(d-c)))
        W[b]/=W[b].sum()+1e-9
    return torch.tensor(W,dtype=torch.float32)
W=bank(); win=torch.hann_window(N)
def feats(path):
    raw=subprocess.run(['ffmpeg','-v','error','-i',path,'-ac','1','-ar',str(SR),'-f','f32le','-'],capture_output=True).stdout
    x=torch.frombuffer(bytearray(raw),dtype=torch.float32)
    out=[]
    for i in range(0,len(x)-N,H*3000):
        seg=x[i:i+H*2999+N]
        s=torch.stft(seg,N,H,window=win,center=False,return_complex=True).abs()**2/ (win.sum()**2)
        out.append(W@s)
    m=torch.cat(out,1)
    return (10*torch.log10(m+1e-9)).numpy().astype(np.float16)
if __name__=='__main__':
    for d,tag in (('train/jamendo/audio','tr'),('jl/mp3','jl')):
        for p in sorted(glob.glob(f'/tmp/vad/{d}/*')):
            if not p.endswith(('.mp3','.ogg')): continue
            o=f'/tmp/vad/feat/{tag}_{os.path.splitext(os.path.basename(p))[0]}.npy'
            
            if not os.path.exists(o):
                try: np.save(o,feats(p))
                except Exception as e: print('bad',p,os.path.getsize(p),e)
    print(len(glob.glob('/tmp/vad/feat/*')))
