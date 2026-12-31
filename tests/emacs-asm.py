"""Compare Darwin ARM64 bridge code and relocations to the system assembler."""
from pathlib import Path
import struct,sys
def text(path):
 data=Path(path).read_bytes()
 off=32
 code=None
 for i in range(struct.unpack_from('<I',data,16)[0]):
  cmd,length=struct.unpack_from('<II',data,off)
  if cmd==2:
   sym,n,strs,_=struct.unpack_from('<IIII',data,off+8)
  if cmd==25:
   for j in range(struct.unpack_from('<I',data,off+64)[0]):
    sec=off+72+j*80
    if data[sec:sec+7]==b'__text\0':
     size,start,align,rel,nrel=struct.unpack_from('<QIIII',data,sec+40)
     code=list(struct.unpack_from(f'<{size//4}I',data,start))
  off+=length
 assert code is not None
 reloc={}
 for i in range(nrel):
  pos,flags=struct.unpack_from('<II',data,rel+8*i)
  idx=flags&0xffffff
  assert idx<n and flags&0x8000000
  p=strs+struct.unpack_from('<I',data,sym+16*idx)[0]
  name=data[p:data.index(b'\0',p)]
  reloc[pos]=(name,flags>>24)
 return code,reloc
if __name__ == "__main__":
 for filename in ('core','lispect-posix','lispect-port'):
  a,r=text(Path(sys.argv[1])/(filename+'.o'))
  b,s=text(Path(sys.argv[2])/(filename+'.o'))
  diffs=[(hex(i*4),hex(x),hex(y)) for i,(x,y) in enumerate(zip(a,b)) if x!=y]
  print(filename,len(a),len(b),len(r),len(s),len(diffs),diffs[:8],list(set(r.items())^set(s.items()))[:3])
  assert a==b and r==s
