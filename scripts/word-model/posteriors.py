import sys,os,glob,subprocess,numpy as np,torch,types
sys.path.insert(0,'/home/claude/jhuang448/lyricsalignment-multilingual')
torch.set_num_threads(2)
# the repository's model file wants torchaudio for its features only; these are the same features
ta=types.ModuleType('torchaudio'); ta.transforms=types.SimpleNamespace(MelSpectrogram=lambda **k: torch.nn.Identity()); sys.modules['torchaudio']=ta
u=types.ModuleType('utils'); u.notes_to_pc=None; sys.modules['utils']=u
from model import AcousticModel
SR=22050
def bank(n_mels=128,n_fft=512,sr=SR):
    f=torch.linspace(0,sr//2,n_fft//2+1); m=lambda x:2595*np.log10(1+x/700); inv=lambda x:700*(10**(x/2595)-1)
    pts=torch.tensor(inv(np.linspace(m(0.),m(sr/2),n_mels+2)),dtype=torch.float32); d=pts[1:]-pts[:-1]; s=pts[None]-f[:,None]
    return torch.clamp(torch.minimum(-s[:,:-2]/d[:-1],s[:,2:]/d[1:]),min=0).T
B=bank(); W=torch.hann_window(512)
def mel(x): return B@(torch.stft(x,512,256,window=W,center=True,pad_mode='reflect',return_complex=True).abs()**2)
def load(p='baseline'):
    net=AcousticModel(1,256,72,32,1,0.1); sd=torch.load('/home/claude/jhuang448/lyricsalignment-multilingual/checkpoints/checkpoint_Baseline',map_location='cpu',weights_only=True)
    net.load_state_dict(sd['model_state_dict']); net.eval(); return net
def audio(p): return torch.frombuffer(bytearray(subprocess.run(['ffmpeg','-v','error','-i',p,'-ac','1','-ar',str(SR),'-f','f32le','-'],capture_output=True).stdout),dtype=torch.float32)
def run(net,x):
    M=mel(x); T=M.shape[1]//3*3; M=M[:,:T]; out=[]; C=3*860; O=3*60
    with torch.no_grad():
        for a in range(0,T,C):
            i,j=max(0,a-O),min(T,a+C+O); y=torch.log_softmax(net(M[None,None,:,i:j]),2)[0]; out.append(y[(a-i)//3:(a-i)//3+(min(a+C,T)-a)//3])
    return torch.cat(out).numpy()
if __name__=='__main__':
    net=load(); print(sum(p.numel() for p in net.parameters()))
    for p in sorted(glob.glob('/tmp/vad/jl/mp3/*.mp3')):
        o='/tmp/wa/post/'+os.path.basename(p)[:-4]+'.npy'
        if not os.path.exists(o): np.save(o,run(net,audio(p)).astype(np.float16))
    print('done')
