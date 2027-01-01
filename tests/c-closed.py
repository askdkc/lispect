"""Native reductions, rejected lookalikes and Darwin ABI checks."""
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CLI, UNIT = (Path(s).resolve(strict=True) for s in sys.argv[1:3])
BENCH = runpy.run_path(str(ROOT / 'bench/native/c-family.py'))
NO_TOOLS = {'PATH': '/nonexistent'}


def compile_pair(folder, p, c, language='c', options=(), reject=False):
    provider, consumer = folder/'one.c', folder/'two.c'
    provider.write_text('#include <stdint.h>\n' + p)
    consumer.write_text('#include <stdint.h>\n' + c)
    stage = folder/'objects'
    stage.mkdir()
    r = subprocess.run([UNIT, '--closed-c', stage, language, provider, consumer, *options],
                       capture_output=True, text=True, env=NO_TOOLS)
    if reject:
        assert r.returncode and not (stage/'consumer.o').exists(), r.stdout
        return None
    assert not r.returncode, r.stderr
    return {row.split()[0]: row.split()[1:] for row in r.stdout.splitlines()}


def check(folder, source, cpp=False):
    stage = folder/'objects'
    main = folder/('driver.cpp' if cpp else 'driver.c')
    main.write_text('#include <stdint.h>\n#include <assert.h>\n' + source)
    exe = folder/'program'
    subprocess.run(['clang++' if cpp else 'clang', '-O3', main, stage/'provider.o', stage/'consumer.o',
                    '-o', exe], check=True)
    subprocess.run([exe], check=True, timeout=12)


def scalar(folder):
    provider = '''
uint64_t f(uint64_t a,uint64_t b){return (a ^ (b>>2))*17;}
volatile uint64_t count;
uint64_t effect(uint64_t x){++count;return x+3;}
uint64_t divide(uint64_t x){return 999/x;}
uint64_t shadow(uint64_t x){return x+1;}
uint64_t signed_shift(int64_t x){uint64_t z=0;while(x){x>>=1;z++;}return z;}
uint64_t stride(uint64_t n,uint64_t d){uint64_t z=0;for(uint64_t i=0;i<n;i+=2)z+=i/d;return z;}
uint64_t prior(uint64_t n,uint64_t a){uint64_t z=1;for(uint64_t i=0;i<n;i++)z*=a+i;return z;}
uint64_t hidden(uint64_t n,uint64_t d){uint64_t z=1;for(uint64_t i=0;i<n;i++){uint64_t ignored=i/d;z*=d;}return z;}
uint64_t observed(uint64_t n,uint64_t d){uint64_t z=1;for(uint64_t i=0;i<n;i++){count++;z*=d;}return z;}
uint64_t changed(uint64_t x){uint64_t z=0;while(x){z+=x&3;x>>=1;}return z;}
uint64_t state(uint64_t n,uint64_t a,uint64_t x){for(uint64_t i=0;i<n;i++)x=a*x+29;return x;}
uint64_t wrong(uint64_t n,uint64_t a,uint64_t x){for(uint64_t i=0;i<n;i++)x=a*x-i;return x;}
'''
    consumer = '''
extern uint64_t f(uint64_t,uint64_t),effect(uint64_t),divide(uint64_t);
static uint64_t shadow(uint64_t x){return x-1;}
uint64_t stable(uint64_t n,uint64_t x){uint64_t z=0;for(uint64_t i=0;i<n;i++)z+=f(7,x)+i;return z;}
uint64_t local(uint64_t n,uint64_t x){uint64_t z=0;for(uint64_t i=0;i<n;i++)z+=shadow(x)+i;return z;}
uint64_t effects(uint64_t n,uint64_t x){uint64_t z=0;for(uint64_t i=0;i<n;i++)z+=effect(x)+i;return z;}
uint64_t varying(uint64_t n,uint64_t x){uint64_t z=0;for(uint64_t i=0;i<n;i++)z+=f(7,x+i)+i;return z;}
uint64_t partial(uint64_t n,uint64_t x){uint64_t z=0;for(uint64_t i=0;i<n;i++)z+=divide(x)+i;return z;}
'''
    digits = [2, 3, 10, 17, 97, 65536]
    shifts = [1, 3, 7, 32, 63]
    driver = ['''extern uint64_t stable(uint64_t,uint64_t), local(uint64_t,uint64_t), effects(uint64_t,uint64_t);
extern uint64_t varying(uint64_t,uint64_t),partial(uint64_t,uint64_t),state(uint64_t,uint64_t,uint64_t);
extern volatile uint64_t count;''']
    calls = []
    expected = {'@stable': ['invariant-call-sum', '@f'], '@state': ['affine-state']}
    for kind, values, op, rule in [('d', digits, '/=', 'radix-digits'), ('w', shifts, '>>=', 'shift-count')]:
        for val in values:
            name = kind + str(val)
            expected['@' + name] = [rule]
            provider += f'uint64_t {name}(uint64_t x){{uint64_t r=0;while(x){{r++;x{op}{val};}}return r;}}\n'
            driver.append(f'extern uint64_t {name}(uint64_t);')
            calls.append(f'{{uint64_t r=0,t=x;while(t){{r++;t{op}{val};}}assert({name}(x)==r);}}')
    sites = compile_pair(folder, provider, consumer)
    assert sites == expected, sites
    driver.append('''int main(void) {
 assert(partial(0,0)==0 && state(0,5,9)==9);
 uint64_t seed=1;
 for (uint64_t j=0;j<16000;j++) {
   seed = seed*UINT64_C(6364136223846793005)+1;
   uint64_t x = j==0 ? 0 : j==1 ? UINT64_MAX : j<66 ? UINT64_C(1)<<(j-2) : seed;
   uint64_t n=j%43,s=0,t=0,y=x;
   for (uint64_t i=0;i<n;i++) {
     s+=(7^(x>>2))*17+i;t+=(7^((x+i)>>2))*17+i;y=seed*y+29;
   }
   assert(stable(n,x)==s && varying(n,x)==t && state(n,seed,x)==y);
   assert(local(n,x)==n*(x-1)+n*(n-1)/2);
   uint64_t before=count;
   assert(effects(n,x)==n*(x+3)+n*(n-1)/2 && count==before+n);
''')
    check(folder, '\n'.join(driver + calls + ['} return 0;}']))


def streams(folder):
    p = '''
uint64_t read_once(const uint64_t *p){return *p;}
uint64_t every(volatile const uint64_t *p){return *p;}
'''
    prefix = 'extern uint64_t read_once(const uint64_t *),every(volatile const uint64_t *);\n'
    loop = '''uint64_t scatter(uint64_t n,uint64_t *__restrict to,const uint64_t *__restrict from,uint64_t x){
 uint64_t s=0;for(uint64_t i=0;i<n;i++){to[i]=i^x;s+=read_once(from);}return s;}\n'''
    cases = [('alias', loop.replace('__restrict', '')), ('side', loop.replace('read_once', 'every')),
             ('extra', loop.replace('s+=', 'to[i]=0;s+=')), ('twice', loop.replace('s+=', 's+=read_once(from);s+=')),
             ('step', loop.replace('i++', 'i+=2')), ('offset', loop.replace('to[i]', 'to[i+1]'))]
    code = prefix + loop + ''.join(x.replace('scatter', name) for name, x in cases)
    sites = compile_pair(folder, p, code)
    assert sites == {'@scatter': ['invariant-load', '@read_once']}, sites
    check(folder, '''
extern uint64_t scatter(uint64_t,uint64_t*,const uint64_t*,uint64_t);
extern uint64_t alias(uint64_t,uint64_t*,const uint64_t*,uint64_t);
int main(void) {
 uint64_t out[262],v=0xfecd31ac4bff03efULL,k=7;
 assert(scatter(0,0,0,k)==0);
 for (unsigned n=0;n<260;n++){
   k=k*101+9;
   out[0]=97;out[n+1]=17;
   assert(scatter(n,out+1,&v,k)==n*v);
   assert(out[0]==97 && out[n+1]==17);
   for(unsigned j=0;j<n;j++)assert(out[j+1]==(j^k));
   out[0]=v;
   assert(alias(n,out,out,k)==n*k);
 }
}''')


def bytes_and_crc(folder):
    def source(name):
        return BENCH['prepare'](name, folder/name)[0].read_text()

    a = source('membership').split('int control(')[0]
    b = source('equality').split('int control(')[0]
    z = source('terminator')
    crc = source('crc')
    probes = [
        a.replace('4096]', '4095]'), a.replace('i++', 'i+=2'), a.replace('==needle', '!=needle'),
        a.replace('return 1', 'return 5'), b.replace('4096]', '4095]', 1).replace('4096]', '4095]'),
        b.replace('!=b[i]', '==b[i]'), b.replace('return 0', 'return 2'),
        b.replace('i<4096', 'i<=4096'), z.split('uint64_t control(')[0].replace('x[n]', 'x[n+1]'),
        z.split('uint64_t control(')[0].replace('x[n]', 'x[n]!=33'),
        crc.replace('0xedb88320u', '0xedb88321u'), crc.replace('j<8', 'j<9')]
    test = a+b+z+crc
    for i, item in enumerate(probes):
        for name in ('contains', 'equal_fixed', 'length', 'crcstep', 'crcseven'):
            item = item.replace(name, name + str(i))
        test += item
    c = 'int unused(void){return 0;}'
    off = folder/'off'
    off.mkdir()
    assert compile_pair(off, test, c) == {}
    opts = ['--hosted-libcalls', '--crc-instructions']
    expected = ['arm64-terminator', 'crc32-byte', 'hosted-memchr', 'hosted-memcmp']
    for lang in ('c', 'cpp'):
        here = folder/lang
        here.mkdir()
        sites = compile_pair(here, test, c, lang, opts)
        assert sorted(v[0] for v in sites.values()) == expected, sites
        check(here, '''
extern uint64_t length(const unsigned char *);
int main(void){
  unsigned char s[528]={0};
  for(int start=0;start<16;start++){
    for(int i=0;i<512;i++){
      s[start+i]=0;
      assert(length(s+start)==(unsigned)i);
      s[start+i]=0x81;
    }
    s[start]=0;
  }
}
''', cpp=lang=='cpp')
    override = folder/'override'
    override.mkdir()
    compile_pair(override, a, 'int memchr(void){return 0;}', options=opts, reject=True)


def word_arrays(folder):
    # A changed comparison, return value, width or mask invalidates the
    # recurrence. An unrelated call or volatile effect must stay visible.
    arithmetic = '''
uint64_t sub(uint64_t d,uint64_t n){if(!d)return n;while(n>=d)n-=d;return n;}
uint64_t shifted(uint64_t d,uint64_t n){if(!d)return 0;while(n>=d)n-=d;return n;}
uint64_t skip(uint64_t n,uint64_t d){if(!d)return n;while(n>d)n-=d;return n;}
uint64_t square(uint64_t n){uint64_t k=0,v=1;while(n>=v){n-=v;k++;v+=2;}return k;}
uint64_t even(uint64_t n){uint64_t k=0,v=2;while(n>=v){n-=v;k++;v+=2;}return k;}
uint64_t missing(uint64_t n){uint64_t k=0,v=1;while(n>=v){n-=v;k++;v+=3;}return k;}
uint64_t dilate(uint32_t x){uint64_t r=0;for(unsigned k=0;k<32;k++)r|=((uint64_t)((x>>k)&1u))<<(2*k);return r;}
uint64_t limit(uint32_t x){uint64_t r=0;for(unsigned k=0;k<31;k++)r|=((uint64_t)((x>>k)&1u))<<(2*k);return r;}
uint64_t shifted_bit(uint32_t x){uint64_t r=0;for(unsigned k=0;k<32;k++)r|=((uint64_t)((x>>k)&1u))<<(2*k+1);return r;}
uint64_t swapped(uint32_t x){uint64_t r=0;for(unsigned k=0;k<32;k++)r^=((uint64_t)((x>>k)&1u))<<(2*k);return r;}
'''
    mod = '''uint64_t scale(uint32_t d,const uint32_t *p,uint64_t n){
  if(!d)return 0;uint64_t v=0;for(uint64_t i=0;i<n;i++) v+=p[i]%d;return v;}\n'''
    variants = [('vol', mod.replace('const uint32_t', 'volatile const uint32_t')),
                ('index', mod.replace('p[i]', 'p[i+1]')), ('guard', mod.replace('return 0', 'return 42')),
                ('wrong', mod.replace('%d', '%(d|1)')), ('twice', mod.replace('p[i]%d', 'p[i]%d+p[i]')),
                ('skip2', mod.replace('i++', 'i+=2'))]
    p = arithmetic + mod + ''.join(x.replace('scale', name) for name, x in variants) + '''
volatile uint64_t events;
void set(uint64_t *p,uint64_t v){*p=v;}
void alert(uint64_t *p,uint64_t v){++events;*p=v;}
void observe(volatile uint64_t *p,uint64_t v){*p=v;}
void different(uint64_t *p,uint64_t v){*p=v+1;}
'''
    c = '''
void set(uint64_t*,uint64_t);
void alert(uint64_t*,uint64_t);
void observe(volatile uint64_t*,uint64_t);
void different(uint64_t*,uint64_t);
void progress(uint64_t n,uint64_t step,uint64_t *p,uint64_t seed){
  for(uint64_t i=0;i<n;i++)set(p+i,seed+i*step);
}
void tail(uint64_t *p,uint64_t x){set(p,x);}
void side(uint64_t *p,uint64_t x){alert(p,x);observe(p,x);different(p,x);}
'''
    found = compile_pair(folder, p, c)
    assert found == {'@sub': ['subtractive-remainder'], '@square': ['integer-square-root'],
                     '@dilate': ['bit-dilation'], '@scale': ['reciprocal-modulo'],
                     '@tail': ['single-store', '@set'], '@progress': ['progression-store']}, found
    check(folder, '''
#include <sys/mman.h>
#include <unistd.h>
extern void progress(uint64_t,uint64_t,uint64_t*,uint64_t);
extern void tail(uint64_t*,uint64_t),side(uint64_t*,uint64_t);
extern uint64_t scale(uint32_t,const uint32_t*,uint64_t);
extern uint64_t square(uint64_t),sub(uint64_t,uint64_t),dilate(uint32_t);
extern volatile uint64_t events;
int main(void){
 size_t size=sysconf(_SC_PAGESIZE);
 char *raw=(char*)mmap(0,2*size,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);
 assert(raw!=MAP_FAILED && !mprotect(raw+size,size,PROT_NONE));
 uint64_t z=1;
 assert(scale(0,0,99)==0 && scale(3,0,0)==0 && square(UINT64_MAX)==UINT32_MAX);
 assert(dilate(UINT32_MAX)==0x5555555555555555ULL);
 progress(0,5,0,7);
 for(unsigned i=0;i<32;i++)assert(dilate(1u<<i)==(1ULL<<(i*2)));
 for(unsigned n=0;n<258;n++){
   z=z*6364136223846793005ULL+1;
   uint64_t step=~(z>>1),*end=(uint64_t*)(raw+size)-n;
   end[-1]=123;
   progress(n,step,end,z);
   assert(end[-1]==123);
   for(unsigned j=0;j<n;j++)assert(end[j]==z+j*step);
   uint32_t *a=(uint32_t*)(raw+size)-n;
   for(unsigned j=0;j<n;j++)a[j]=j==0?UINT32_MAX:(uint32_t)(z+j*step);
   uint32_t ds[]={0,1,2,3,7,11,16,257,65535,65536,0x80000000u,0x80000001u,UINT32_MAX,(uint32_t)z};
   for(unsigned j=0;j<sizeof(ds)/sizeof(*ds);j++){
     uint32_t d=ds[j];uint64_t sum=0;
     if(d)for(unsigned k=0;k<n;k++)sum+=a[k]%d;
     assert(scale(d,a,n)==sum && sub(d,z)==(d?z%d:z));
   }
   uint64_t x=(uint32_t)z;
   assert(square(x*x)==x);
   if(x)assert(square(x*x-1)==x-1);
   assert(square(x*x+1)==(x?x:1));
 }
 uint64_t out;
 tail(&out,31);
 assert(out==31);side(&out,8);
 assert(out==9 && events==1);
 munmap(raw,2*size);
}''')


def periods(folder):
    rules = ("periodic-byte-sum", "subset-count", "saturating-byte-sum")
    options = [arg for rule in rules for arg in ("--opt-in", rule)]
    for language in ("c", "cpp"):
        directory = folder/language
        directory.mkdir()
        pieces, expected = [], {}
        for width in (1, 4, 8, 16, 32, 256):
            pieces.append(f"""uint64_t table{width}(const uint8_t *data,uint64_t n){{
              uint64_t total=0;for(uint64_t j=0;j<n;j++) total+=data[j&{width-1}];return total;}}""")
            expected[f"@table{width}"] = [rules[0]]
        for name, size, cap in [("capped", 64, 3001), ("partial", 129, 16387), ("maximum", 8192, 3000000)]:
            a = f"const uint8_t a[static {size}]" if language == "c" else f"const uint8_t (&a)[{size}]"
            pieces.append(f"""uint32_t {name}({a}) {{
              uint32_t s=0;for(unsigned j=0;j<{size};j++){{
              uint32_t v=s+a[j];s=v>{cap}u?{cap}u:v;}}return s;}}""")
            expected["@"+name] = [rules[2]]
        pieces.append("""uint64_t required(uint64_t l,uint64_t h,uint64_t mask){
          uint64_t out=0;for(uint64_t j=l;j<h;++j)out+=(j&mask)==mask;return out;}
        uint64_t sparse(const uint8_t *p,uint64_t n){
          uint64_t x=0;for(uint64_t j=0;j<n;++j)x+=p[j&12];return x;}
        uint64_t ordered(const volatile uint8_t *p,uint64_t n){
          uint64_t x=0;for(uint64_t j=0;j<n;++j)x+=p[j&15];return x;}
        uint64_t extra(const uint8_t *p,uint64_t n){
          uint64_t x=0;for(uint64_t j=0;j<n;++j)x+=p[(j&15)+1];return x;}
        uint32_t no_bound(const uint8_t *p){
          uint32_t x=0;for(unsigned j=0;j<64;++j){uint32_t y=x+p[j];x=y>99u?99u:y;}return x;}""")
        expected["@required"] = [rules[1]]
        code = "\n".join(pieces)
        if language == "cpp":
            code = 'extern "C" {\n' + code + '\n}'
        result = compile_pair(directory, code, 'int independent(void){return 9;}', language, options)
        assert result == expected, (language, result)
        check(directory, (ROOT/"tests/c-periods.c").read_text())


def virtual(folder):
    p, c, main, _ = BENCH['prepare']('virtual', folder/'virtual')
    main.write_text('''#include "model.hpp"
#include <cassert>
#include <stdio.h>
#include <utility>
extern uint64_t loop(uint64_t);
extern uint64_t unknown(const Base*,uint64_t);
struct Third final:Base {
 mutable unsigned writes=0;
 uint64_t evaluate(uint64_t x) const override {
  ++writes;
  if(writes==8)throw x;
  return writes+5*x;
 }
};
int main(){
 Third a;
 assert(unknown(nullptr,0)==0);
 assert(unknown(&a,3)==21 && a.writes==3);
 try {unknown(&a,100);return 4;}catch(uint64_t n){assert(n==4 && a.writes==8);}
 assert(instance()==instance() && alternative()!=instance());
 assert(instance()->evaluate(9)==34 && alternative()->evaluate(9)==43);
 puts("side effect, throw, object identity and two dynamic dispatch targets preserved");
}
''')
    exe = folder/'app'
    cmd = [CLI, 'compile', p, c, main, '--unit', UNIT, '--arm64', '--json', '--no-rtti', '-o', exe]
    info = json.loads(subprocess.check_output(cmd))
    assert [s['rule'] for s in info['sites']] == ['closed-virtual-series']
    subprocess.run([exe], check=True, timeout=4)
    old = exe.read_bytes()
    original = p.read_text()
    for text in (original.replace('return x*3', 'static int z; ++z; return x*3'),
                 original.replace('static const Derived', 'static Derived'),
                 original.replace('return x*3', 'return x*x'),
                 original.replace('return x*3', 'if(x) throw 2; return x*3')):
        assert text != original
        p.write_text(text)
        bad = subprocess.run(cmd, capture_output=True)
        assert bad.returncode and not bad.stdout and exe.read_bytes() == old


with tempfile.TemporaryDirectory(prefix='lispect-closed-check-') as root:
    for test in (scalar, streams, bytes_and_crc, virtual, word_arrays, periods):
        if sys.argv[3:] and test.__name__ not in sys.argv[3:]:
            continue
        work = Path(root)/test.__name__
        work.mkdir()
        test(work)
        print('passed', test.__name__)
