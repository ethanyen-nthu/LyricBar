# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Voices in Mandarin, Cantonese, Japanese and Korean for tight.py, which would otherwise only hear the songs' European languages and
# round away what the others need: speech from FLEURS (Conneau et al. 2022, CC BY 4.0), some of it slower and at another pitch, over the songs.
#   asia.py <folder with cmn_hans_cn, yue_hant_hk, ja_jp and ko_kr of FLEURS, unpacked> <folder of songs, which the results join as 60.f32 to 73.f32>
import glob,subprocess,sys,numpy as np
n=60; songs=sorted(glob.glob(sys.argv[2]+'/[0-5][0-9].f32'))
for lang,many in (('cmn_hans_cn',6),('yue_hant_hk',3),('ja_jp',3),('ko_kr',2)):
    files=iter(sorted(glob.glob(f'{sys.argv[1]}/{lang}/**/*.wav',recursive=True)))
    for i in range(many):
        speed,pitch,X,t=(1,.7,.8)[i%3],(1,1.25,.9,1.12)[i%4],[],0
        while t<180*22050:
            how=f'aresample=48000,asetrate={int(48000*pitch)},aresample=22050,atempo={speed/pitch:.4f}'
            x=np.frombuffer(subprocess.run(['ffmpeg','-v','error','-i',next(files),'-af',how,'-ac','1','-f','f32le','-'],capture_output=True).stdout,'f4'); r=np.sqrt((x**2).mean())
            if r>=1e-4: X.append(x/r); t+=len(x)
        x=np.concatenate(X); b=np.resize(np.fromfile(songs[n*7%len(songs)],'f4')[22050*15:],len(x))
        ((x+(.5,.8,.3,1.)[n%4]*b/np.sqrt((b**2).mean()))*.1).astype('f4').tofile(f'{sys.argv[2]}/{n}.f32'); n+=1
