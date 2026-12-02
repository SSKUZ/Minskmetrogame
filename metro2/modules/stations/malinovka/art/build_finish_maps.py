"""Photo-guided seamless albedo maps. Native tile joints remain in geometry.
Deterministic offline preparation; numpy/Pillow are not runtime dependencies.
No photographed signage, people, illumination or joint pattern is embedded.
"""
from pathlib import Path
import numpy as np
from PIL import Image
ROOT=Path(__file__).parent
SIZE=256

def smooth(a,sigma):
    f=np.fft.fftfreq(SIZE)
    return np.fft.ifft2(np.fft.fft2(a)*np.exp(-2*np.pi**2*sigma**2*(f[:,None]**2+f[None,:]**2))).real

def stone(seed,base,amount):
    rng=np.random.default_rng(seed)
    grain=smooth(rng.standard_normal((SIZE,SIZE)),.55);grain/=grain.std()
    aggregate=smooth(rng.standard_normal((SIZE,SIZE)),2.0);aggregate/=aggregate.std()
    coarse=smooth(rng.standard_normal((SIZE,SIZE)),12);coarse/=coarse.std()
    value=grain*amount+aggregate*amount*.28+coarse*.8-np.maximum(-grain-1.6,0)*amount*.6
    rgb=np.array(base)[None,None,:]+value[:,:,None]
    return Image.fromarray(np.uint8(np.clip(rgb,0,255)),'RGB')
for name,seed,base,amount in [
    ('floor_clean.png',9014,(204,201,187),5.0),
    ('stair_clean.png',9024,(191,189,176),4.6),
    ('wall_clean.png',9016,(211,208,195),2.3),
    ('dark_clean.png',9015,(46,49,45),3.7)]:
    stone(seed,base,amount).save(ROOT/name,optimize=True)
rng=np.random.default_rng(8974)
y,x=np.mgrid[0:SIZE,0:SIZE]/SIZE
fibre=np.sin(2*np.pi*(y*19+.14*np.sin(2*np.pi*x)))+np.sin(2*np.pi*(y*47+.08*np.sin(4*np.pi*x)))*.32
noise=smooth(rng.standard_normal((SIZE,SIZE)),.6);noise/=noise.std()
value=fibre*4.5+noise*1.6
rgb=np.array([181,139,79])[None,None,:]+value[:,:,None]*np.array([1.0,.83,.5])[None,None,:]
Image.fromarray(np.uint8(np.clip(rgb,0,255)),'RGB').save(ROOT/'oak_clean.png',optimize=True)
