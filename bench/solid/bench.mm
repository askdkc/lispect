#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <numeric>
#include <thread>
#include <vector>

extern "C" int64_t lispect1(int64_t, int64_t, int64_t);
extern "C" int64_t lispect4(int64_t, int64_t, int64_t);

extern "C" int64_t automatic1(int64_t, int64_t, int64_t);
extern "C" int64_t automatic4(int64_t, int64_t, int64_t);

using Clock = std::chrono::steady_clock;
double elapsed(Clock::time_point t) {
    return std::chrono::duration<double,std::milli>(Clock::now()-t).count();
}
template<class T>
__attribute__((noinline)) int64_t count(T lo,T hi,T bits,T radius,T bore) {
    T mask=(T(1)<<bits)-1, mid=T(1)<<(bits-1);
    T n=0;
    for(T i=lo;i<hi;++i) {
        T x=(i&mask)-mid, y=((i>>bits)&mask)-mid, z=(i>>(2*bits))-mid;
        T a=x+3,b=y-5,c=z+7;
        n+= x*x+y*y+z*z<=radius*radius && a*a+b*b>bore*bore
            && b*b+c*c>bore*bore && c*c+a*a>bore*bore;
    }
    return n;
}
template<class T>
int64_t parallel(T bits,T r,T h) {
    T n=T(1)<<(bits*3), step=n/4;
    std::thread workers[3];
    int64_t sums[4];
    for(int j=0;j<3;++j)
        workers[j]=std::thread([&,j]{sums[j]=count<T>(j*step,(j+1)*step,bits,r,h);});
    sums[3]=count<T>(3*step,n,bits,r,h);
    for(auto &w:workers)w.join();
    return std::accumulate(sums,sums+4,int64_t(0));
}
// Independent oracle in coordinate order, testing one solid and three voids.
int64_t oracle(int mid,int r,int h) {
    int64_t n=0;
    auto sq=[](int x){return x*x;};
    for(int z=-mid; z<mid; z++)for(int y=-mid; y<mid; y++)for(int x=-mid; x<mid; x++) {
        if(sq(z)+sq(y)+sq(x)>sq(r))continue;
        if(std::min({sq(x+3)+sq(y-5),sq(y-5)+sq(z+7),sq(z+7)+sq(x+3)})>sq(h))++n;
    }
    return n;
}
void stats(const char *name,std::vector<double> samples) {
    std::sort(samples.begin(),samples.end());
    printf("%-19s %9.4f %9.4f %9.4f\n",name,samples.front(),(samples[(samples.size()-1)/2]+samples[samples.size()/2])/2,samples.back());
}

// Lispect supplies all generated descriptors, grid arithmetic and shaders.
// The hand kernels use the same queue/buffer/dispatch/host reduction code.
#define LP_LIBRARY
#define LP_PROGRAM generated_voxels
#include "voxel.inc"
#undef LP_PROGRAM
#define LP_PROGRAM generated_columns
#include "column.inc"
#undef LP_PROGRAM
#define LP_PROGRAM automatic_columns
#include "automatic.inc"
#undef LP_PROGRAM
#define LP_PROGRAM generated_transform
#include "transform.inc"
#undef LP_PROGRAM
#define LP_PROGRAM generated_tail
#include "tail.inc"
#undef LP_PROGRAM

static int root(int v) {
    int n=0;
    for(int step=512;step;step>>=1) {
        int j=n+step;
        if(j*j<=v)n=j;
    }
    return n;
}
// A second, tuned C++ reference uses the same exact-in-range sqrt
// lowering as the ARM64 interval worker.
template<bool fast> int extent(int x) {
    return fast ? static_cast<int>(std::sqrt(static_cast<float>(x))) : root(x);
}
template<bool fast>
__attribute__((noinline)) static int64_t columns(int begin,int end,int bits,int r,int h) {
    int m=1<<(bits-1), total=0;
    for(int i=begin;i<end;i++){
        int x=(i&((1<<bits)-1))-m,y=(i>>bits)-m;
        int a=x+3,b=y-5;
        int dz2=r*r-x*x-y*y, hole=h*h-std::min(a*a,b*b);
        int z=extent<fast>(std::max(0,dz2)),d=extent<fast>(std::max(0,hole));
        int first=std::max(-z,-m),last=std::min(z,m-1);
        int cut=hole<0?0:std::max(0,std::min(last,d-7)-std::max(first,-d-7)+1);
        total+=dz2<0||a*a+b*b<=h*h?0:last-first+1-cut;
    }
    return total;
}
template<bool fast=false>
static int64_t parallel_columns(int bits,int r,int h){
    int step=(1<<(2*bits))/4;
    int64_t sums[4];
    std::thread workers[3];
    for(int i=0;i<3;i++)
        workers[i]=std::thread([&,i]{sums[i]=columns<fast>(i*step,(i+1)*step,bits,r,h);});
    sums[3]=columns<fast>(3*step,step*4,bits,r,h);
    for(auto &t:workers)t.join();
    return std::accumulate(sums,sums+4,int64_t(0));
}
static std::string read_source(const char *name) {
    std::ifstream src(name);
    if(!src)throw std::runtime_error("missing handwritten Metal source");
    return {std::istreambuf_iterator<char>(src),std::istreambuf_iterator<char>()};
}
static std::vector<uint8_t> raw(const std::vector<float> &v){
    const auto *p=reinterpret_cast<const uint8_t*>(v.data());return {p,p+4*v.size()};
}
static void checks(id<MTLDevice> dev,lp::Kernel& voxels,lp::Kernel& cols,lp::Kernel& autoGPU) {
    // Exercise a non-SIMD-sized map, including float3 padding and
    // nonsymmetric matrices to distinguish row and column ordering.
    lp::Kernel transform(generated_transform(),dev),tail(generated_tail(),dev);
    std::vector<float> v,m,expected;
    for(int i=0;i<513;i++) {
        float x=i;
        v.insert(v.end(),{x,2,3});
        m.insert(m.end(),{1,2,3,4,5,6,7,8,9});
        expected.insert(expected.end(),{x+30,2*x+36,3*x+42});
    }
    transform.prepare({513},{raw(v),raw(m)});transform.dispatch();
    if(transform.download()!=raw(expected))throw std::runtime_error("transform mismatch");
    for(int n:{1,31,32,33,255,256,257,65539}){
        tail.prepare({n});
        if(tail.dispatch()!=uint64_t(n))throw std::runtime_error("partial SIMD group mismatch");
    }
    for(int r:{0,1,19,32,46,256})for(int h:{0,5,19,33,256}) {
        auto expectedCount=uint64_t(oracle(32,r,h));
        voxels.prepare({6,r,h});cols.prepare({6,r,h});autoGPU.prepare({6,r,h});
        if(voxels.dispatch()!=expectedCount||cols.dispatch()!=expectedCount
           ||autoGPU.dispatch()!=expectedCount||uint64_t(automatic4(6,r,h))!=expectedCount)
            throw std::runtime_error("voxel or interval boundary mismatch");
    }
    printf("checks passed: 513 transforms, 8 SIMD tail sizes, 30 boundary solids\n");
}

int main(int argc,char **argv) {
 @autoreleasepool {
  try {
    if(argc!=3 && !(argc==4 && !strcmp(argv[3],"--batch")))return 1;
    auto start=Clock::now();
    auto dev=MTLCreateSystemDefaultDevice();
    if(!dev)throw std::runtime_error("no accessible Metal device");
    printf("%s device setup %.4f ms\n",dev.name.UTF8String,elapsed(start));
    auto hand=read_source(argv[1]),handcols=read_source(argv[2]);
    hand.replace(hand.find("void volume("),12,"void lp_main(");
    auto a=generated_voxels(),b=generated_columns();
    a.source=hand.c_str();b.source=handcols.c_str();
    constexpr int k=15,runs=15;
    const char *names[k]={"Lispect i64 1","Lispect i64 4","C++ i64 1","C++ i64 4",
      "C++ i32 1","C++ i32 4","C++ i32 columns 4","C++ sqrt columns 4","Auto CPU 1","Auto CPU up to 4","Metal voxel","Lispect GPU voxel",
      "Metal columns","Lispect GPU columns","Auto GPU"};
    std::vector<lp::Kernel> pipelines;
    pipelines.reserve(5);
    int index=10;
    for(auto &program:{a,generated_voxels(),b,generated_columns(),automatic_columns()}) {
        auto t=Clock::now();
        pipelines.emplace_back(program,dev);
        printf("%s pipeline setup %.4f ms\n",names[index++],elapsed(t));
    }
    checks(dev,pipelines[1],pipelines[3],pipelines[4]);
    for(int bits:{6,8,9}){
        int side=1<<bits,r=side*7/16,h=side*7/64,n=1<<(3*bits);
        int64_t expected=oracle(side/2,r,h);
        printf("side=%d radius=%d bore=%d occupied=%lld\n",side,r,h,(long long)expected);
        for(auto &kernel:pipelines)kernel.prepare({bits,r,h});
        std::vector<double> samples[k],gpu[5],host[5];
        for(int trial=0;trial<=runs;trial++)for(int j=0;j<k;j++) @autoreleasepool {
            // Each row goes first once. Vary the step to change its predecessor.
            constexpr int steps[]={1,2,4,7,8,11,13,14};
            int variant=(trial+j*steps[trial%8])%k;
            int64_t got;
            double compute=0,reduce=0;
            auto t=Clock::now();
            switch(variant){
              case 0: got=lispect1(bits,r,h);break;
              case 1: got=lispect4(bits,r,h);break;
              case 2: got=count<int64_t>(0,n,bits,r,h);break;
              case 3: got=parallel<int64_t>(bits,r,h);break;
              case 4: got=count<int32_t>(0,n,bits,r,h);break;
              case 5: got=parallel<int32_t>(bits,r,h);break;
              case 6: got=parallel_columns(bits,r,h);break;
              case 7: got=parallel_columns<true>(bits,r,h);break;
              case 8: got=automatic1(bits,r,h);break;
              case 9: got=automatic4(bits,r,h);break;
              default: got=pipelines[variant-10].dispatch(&compute,&reduce);
            }
            double ms=elapsed(t);
            if(got!=expected){fprintf(stderr,"%s failed: %lld\n",names[variant],(long long)got);return 9;}
            if(trial){
                samples[variant].push_back(ms);
                if(variant>=10){gpu[variant-10].push_back(compute);host[variant-10].push_back(reduce);}
            }
        }
        printf("15 rotating trials, milliseconds, min / median / max\n");
        for(int j=0;j<k;++j){
            stats(names[j],samples[j]);
            if(j>=10){stats("  GPU interval",gpu[j-10]);stats("  shared reduction",host[j-10]);}
        }
    }
    // Throughput for sixteen different shapes. Include submission, waits
    // and reduction. All five GPU paths use the identical batch launcher.
    if(argc==4){
        constexpr int queries=16,variants=10;
        std::vector<std::vector<int>> jobs;
        std::vector<uint64_t> truth;
        for(int i=0;i<queries;i++){
            int r=209+i,h=41+i;
            jobs.push_back({9,r,h});truth.push_back(oracle(256,r,h));
        }
        const char *rows[]={"Lispect i64 4","C++ i32 4","C++ i32 columns 4","C++ sqrt columns 4","Auto CPU up to 4",
          "Metal voxel","Lispect GPU voxel","Metal columns","Lispect GPU columns","Auto GPU"};
        std::vector<double> totals[variants];
        for(int trial=0;trial<=10;trial++)for(int j=0;j<variants;j++) @autoreleasepool {
            constexpr int steps[]={1,3,7,9};
            int variant=(trial+j*steps[trial%4])%variants;
            auto t=Clock::now();
            std::vector<uint64_t> got;
            if(variant>=5)got=pipelines[variant-5].batch(jobs);
            else for(auto &p:jobs){
                if(variant==0)got.push_back(lispect4(p[0],p[1],p[2]));
                else if(variant==1)got.push_back(parallel<int32_t>(p[0],p[1],p[2]));
                else if(variant==3)got.push_back(parallel_columns<true>(p[0],p[1],p[2]));
                else if(variant==4)got.push_back(automatic4(p[0],p[1],p[2]));
                else got.push_back(parallel_columns(p[0],p[1],p[2]));
            }
            double ms=elapsed(t);
            if(got!=truth)throw std::runtime_error("wrong batched answer");
            if(trial)totals[variant].push_back(ms/queries);
        }
        printf("512 cubed, batch of 16 different radii, 10 trials, ms/query min / median / max\n");
        for(int j=0;j<variants;j++)stats(rows[j],totals[j]);
    }
    printf("all runs match\n");return 0;
  }catch(const std::exception &ex){fprintf(stderr,"%s\n",ex.what());return 2;}
 }
}
