#!/usr/bin/env python3
"""Build an opaque 1024px Astra iOS app icon without external dependencies."""
import math
import pathlib
import struct
import zlib
import json

size = 1024
def segment(x, y, ax, ay, bx, by):
    dx, dy = bx-ax, by-ay
    t = max(0., min(1., ((x-ax)*dx+(y-ay)*dy)/(dx*dx+dy*dy)))
    return math.hypot(x-ax-t*dx, y-ay-t*dy)
def blend(a,b,t):
    return tuple(round(v+(w-v)*t) for v,w in zip(a,b))
def coverage(distance,radius):
    return max(0.,min(1.,radius+0.5-distance))
raw=bytearray()
for y in range(size):
    raw.append(0)
    for x in range(size):
        glow=max(0.,1.-math.hypot((x-390)/820,(y-240)/820))
        c=blend((9,10,14),(39,42,51),glow)
        # Geometric A, inspired by the existing Astra mark.
        distance=min(segment(x,y,252,760,512,220),segment(x,y,512,220,772,760))
        c=blend(c,(242,244,249),coverage(distance,28))
        distance=segment(x,y,369,565,655,565)
        c=blend(c,(242,244,249),coverage(distance,24))
        # Small violet accent at the apex.
        distance=math.hypot(x-512,y-220)
        c=blend(c,(173,178,255),coverage(distance,24))
        raw.extend(c)
def chunk(kind,data):
    return struct.pack('>I',len(data))+kind+data+struct.pack('>I',zlib.crc32(kind+data)&0xffffffff)
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',size,size,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw,9))+chunk(b'IEND',b'')
assets=pathlib.Path('AstraStudent/Assets.xcassets')
icon=assets/'AppIcon.appiconset'
icon.mkdir(parents=True,exist_ok=True)
(assets/'Contents.json').write_text(json.dumps({'info':{'author':'xcode','version':1}}))
(icon/'Contents.json').write_text(json.dumps({'images':[{'filename':'AppIcon.png','idiom':'universal','platform':'ios','size':'1024x1024'}],'info':{'author':'xcode','version':1}}))
(icon/'AppIcon.png').write_bytes(png)
print('Generated 1024×1024 RGB Astra icon')
