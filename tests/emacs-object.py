"""Exercise ARM64 generation on all typed modules without invoking an external compiler."""
from concurrent.futures import ThreadPoolExecutor
import argparse
import os
from pathlib import Path
import runpy
import subprocess
import time
ROOT = Path(__file__).resolve().parents[1]
cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('kit', type=Path)
cli.add_argument('dest', type=Path)
cli.add_argument('--compare',type=Path)
cli.add_argument('--tools',type=Path,required=True)
cli.add_argument('--jobs',type=int,default=4)
args = cli.parse_args()
tools = args.tools.resolve()
os.environ['LISPECT_EMACS_BIN']=str(tools)
kit=args.kit.resolve()
dest=args.dest.resolve()
driver=runpy.run_path(str(ROOT/"tools/emacs-kit.py"))
r=driver['REBUILD']
time0=time.perf_counter()
tasks=[]
for g in ('core','gnu','helpers'):
 (dest/g).mkdir(parents=True,exist_ok=True)
 edge=kit/'runtime/closure-dispatch.lisp' if g=='core' else None
 for name,paths,extra,links in r['unit_sources'](kit/g,r['objects'](kit/g),edge):
  tasks.append((paths[0],dest/g/name,extra,links))

def build_one(row):
 src,out,edge,links=row
 data=r['bind_arrays'](src.read_bytes(), links) if links else None
 cmd=[tools/'lispect-object','--unit',src if data is None else '-',out,*edge]
 proc=subprocess.run(cmd,env=dict(os.environ,PATH='/nonexistent'),input=data,capture_output=True)
 if proc.returncode:
  print(out.name,proc.returncode,proc.stderr[:190],flush=True)
  return False
 if args.compare:
  ref=args.compare/out.parent.name/out.name
  if ref.read_bytes()!=out.read_bytes():
   print('different',out.name,out.stat().st_size,ref.stat().st_size,flush=True)
   return False
 return True

with ThreadPoolExecutor(max_workers=args.jobs) as pool:
 result=list(pool.map(build_one,sorted(tasks,key=lambda x:-x[0].stat().st_size)))
print(len(result),'modules,',len(result)-sum(result),'errors',time.perf_counter()-time0)
assert result and all(result)
