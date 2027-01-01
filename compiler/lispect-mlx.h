// Optional native operations for Lispect on Apple silicon. No application model is
// embedded here. Each tensor / buffer / document follows its Lispect node's lifetime.
#pragma once
#define LISPECT_MLX
#define main lispect_main
#include "lispect.h"
#undef main
#include <mlx/mlx.h>
#include <mlx/memory.h>
#include "lispect-window.h"
#include <CommonCrypto/CommonDigest.h>
#include <json-c/json.h>
#include <turbojpeg.h>
#include <chrono>
#include <cmath>
#include <fstream>
#include <future>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <cstddef>
#include <new>
#include <exception>
#include <dispatch/dispatch.h>

int main(int argc, char** argv) try {
    return lispect_main(argc, argv);
} catch (const std::exception& e) {
    std::cerr << "lispect: " << e.what() << '\n';
    return 1;
}

namespace vision {
namespace mx = mlx::core;
using mx::array;
using std::string;
using std::vector;
using Json = std::unique_ptr<json_object,decltype(&json_object_put)>;
using Weights = std::unordered_map<string,array>;
struct Image { int width, height; vector<uint8_t> pixels; };
using Pending = std::shared_future<Image>;
struct Buffer {
    string type;
    vector<uint8_t> pixels;
    vector<float> values;
};
// Store the native object in the GC allocation. Its destructor doubles
// as a runtime type tag. No extra variant allocation or shared control block.
template<typename T> void release(void* raw) {
    std::destroy_at(static_cast<T*>(raw));
}
template<typename T> V managed(T value) {
    static_assert(offsetof(Object,data) % alignof(T) == 0);
    static_assert(alignof(T) <= alignof(std::max_align_t));
    Object* obj = alloc_obj(sizeof(T));
    obj->textlen = 0;
    obj->label = lit("");
    obj->payload = new (obj->data) T(std::move(value));
    obj->release = release<T>;
    return ref(obj);
}
template<typename T> T& get(V v) {
    if (!v.o || v.o->release != release<T>) die("wrong native node type");
    return *static_cast<T*>(v.o->payload);
}
static array& tensor(V v) { return get<array>(v); }
static V text(const string& s) {
    if (s.find('\0') != string::npos) die("NUL in text");
    auto o = alloc_obj(s.size()+1);
    std::memcpy(o->data,s.data(),s.size());
    return ref(o);
}
static int integer(V v) {
    if (v.n < INT_MIN || v.n > INT_MAX) die("value outside MLX integer range");
    return int(v.n);
}
static mx::Shape shape(V xs) {
    mx::Shape out;
    for (; xs.o; xs=p_cdr(xs)) out.push_back(integer(p_car(xs)));
    return out;
}
static int axis(const array& a,V v) {
    auto d = v.n < 0 ? v.n + int(a.ndim()) : v.n;
    if (d < 0 || size_t(d) >= a.ndim()) die("invalid tensor dimension");
    return d;
}
static vector<array> tensors(V xs) {
    vector<array> out;
    for (size_t i=0; i<xs.o->len; ++i) out.push_back(tensor(xs.o->items[i]));
    return out;
}
static mx::Dtype dtype(const string& type) {
    if (type=="f16") return mx::float16;
    if (type=="f32") return mx::float32;
    if (type=="u8") return mx::uint8;
    if (type=="i32") return mx::int32;
    die("invalid tensor type");
}
static double ratio(V a, V b) {
    if (!b.n) die("zero divisor");
    return double(a.n)/b.n;
}
static string read_bytes(const string& path,const string& sha) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    if (!file || file.tellg() < 0 || file.tellg() > (1LL << 31))
        throw std::runtime_error("missing or invalid file: " + path);
    string data(file.tellg(), 0);
    file.seekg(0);
    if (!file.read(data.data(),data.size())) throw std::runtime_error("short read: " + path);
    if (!sha.empty()) {
        uint8_t hash[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(data.data(),data.size(),hash);
        const char* hex="0123456789abcdef";
        string actual;
        for (uint8_t v:hash) { actual+=hex[v>>4]; actual+=hex[v&15]; }
        if (sha!=actual) throw std::runtime_error("fingerprint mismatch: "+path);
    }
    return data;
}
static V json(json_object* obj) {
    if (!obj) die("missing or null JSON value");
    return managed(Json(obj,json_object_put));
}
static json_object* obj(V x) { return get<Json>(x).get(); }
static void expect(V x, json_type type) {
    if (!json_object_is_type(obj(x),type)) die("unexpected JSON type");
}
static Image decode(const string& path,const string& sha) {
    auto jpeg=read_bytes(path,sha);
    std::unique_ptr<void,decltype(&tj3Destroy)> owner(tj3Init(TJINIT_DECOMPRESS),tj3Destroy);
    auto h=owner.get();
    auto bytes=reinterpret_cast<const uint8_t*>(jpeg.data());
    if (!h || tj3DecompressHeader(h,bytes,jpeg.size())) throw std::runtime_error("invalid JPEG");
    int w=tj3Get(h,TJPARAM_JPEGWIDTH), hgt=tj3Get(h,TJPARAM_JPEGHEIGHT);
    if (w<=0 || hgt<=0 || int64_t(w)*hgt>100000000) throw std::runtime_error("invalid JPEG dimensions");
    Image im{w,hgt,vector<uint8_t>(w*hgt)};
    if (tj3Decompress8(h,bytes,jpeg.size(),im.pixels.data(),w,TJPF_GRAY))
        throw std::runtime_error(tj3GetErrorStr(h));
    return im;
}
struct Sample { int a,b,f; };
static vector<Sample> samples(int src,int dst,bool horizontal,bool wide) {
    vector<Sample> ret(dst);
    const float scale=float(src)/dst;
    for (int i=0; i<dst; ++i) {
        float p=std::fma(float(i),scale,0.5f*scale-0.5f);
        int a=horizontal && !wide ? int(p) : int(std::floor(p));
        int f=wide ? 128-int((a+1-p)*128) : 2048-int((a+1-p)*2048+0.5f);
        ret[i]={std::clamp(a,0,src-1),std::clamp(a+1,0,src-1),f};
    }
    return ret;
}
} // namespace vision

static V p_clock_us() {
    using namespace std::chrono;
    return num(duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count());
}
static V p_read_line() {
    publish_stdout();
    std::string s;
    std::getline(std::cin,s);
    return vision::text(s);
}
static V p_write_err(V v) { std::cerr<<str(v); return num(0); }
static V p_text_contains(V s,V t) { return num(strstr(str(s),str(t))!=nullptr); }
static V p_text_replace(V v,V a,V b) {
    std::string s=str(v), x=str(a), y=str(b);
    if (x.empty()) die("empty search text");
    for (size_t pos=0;(pos=s.find(x,pos))!=std::string::npos;pos+=y.size())
        s.replace(pos,x.size(),y);
    return vision::text(s);
}
static V p_json_read(V path,V sha) {
    auto s=vision::read_bytes(str(path),str(sha));
    return vision::json(json_tokener_parse(s.c_str()));
}
static V p_json_get(V x,V key) {
    vision::expect(x,json_type_object);
    auto p=json_object_object_get(vision::obj(x),str(key));
    if (!p) throw std::runtime_error(std::string("missing JSON key: ")+str(key));
    return vision::json(json_object_get(p));
}
static V p_json_at(V x,V i) {
    vision::expect(x,json_type_array);
    return vision::json(json_object_get(json_object_array_get_idx(vision::obj(x),i.n)));
}
static V p_json_size(V x) {
    vision::expect(x,json_type_array);
    return num(json_object_array_length(vision::obj(x)));
}
static V json_text_value(json_object* obj) {
    const char* p=json_object_get_string(obj);
    if (json_object_is_type(obj,json_type_string) && strlen(p)!=size_t(json_object_get_string_len(obj)))
        die("NUL in JSON string");
    return vision::text(p);
}
static V p_json_text(V x) { return json_text_value(vision::obj(x)); }
static V json_int_value(json_object* obj) {
    if (!json_object_is_type(obj,json_type_int)) die("unexpected JSON type");
    return num(json_object_get_int64(obj));
}
static V p_json_int(V x) { return json_int_value(vision::obj(x)); }

// Scalar reads borrow child pointers only for the duration of the call.
// The parent remains rooted and no intermediate Lispect nodes escape.
static json_object* json_child(json_object* obj,V i) {
    if (!json_object_is_type(obj,json_type_array)) die("unexpected JSON type");
    auto child=json_object_array_get_idx(obj,i.n);
    if (!child) die("missing or null JSON value");
    return child;
}
static V p_json_int_at(V x,V i) {
    return json_int_value(json_child(vision::obj(x),i));
}
static V p_json_int_at2(V x,V i,V j) {
    return json_int_value(json_child(json_child(vision::obj(x),i),j));
}
static V p_json_text_at(V x,V i) {
    return json_text_value(json_child(vision::obj(x),i));
}
static V p_json_set_text_mut(V x,V key,V s) {
    vision::expect(x,json_type_object);
    json_object_object_add(vision::obj(x),str(key),json_object_new_string(str(s)));
    return num(0);
}
static V p_json_merged(V x,V y) {
    vision::expect(x,json_type_object);
    vision::expect(y,json_type_object);
    vision::Json out(json_object_new_object(),json_object_put);
    for (V v:{x,y}) {
        json_object_object_foreach(vision::obj(v),key,value) {
            json_object_object_add(out.get(),key,json_object_get(value));
        }
    }
    return vision::text(json_object_to_json_string_ext(out.get(),JSON_C_TO_STRING_PLAIN));
}
static V p_jpeg_gray(V path,V sha) {
    return vision::managed(std::async(std::launch::async,vision::decode,
                           std::string(str(path)),std::string(str(sha))).share());
}
static V p_jpeg_width(V v) { return num(vision::get<vision::Pending>(v).get().width); }
static V p_jpeg_height(V v) { return num(vision::get<vision::Pending>(v).get().height); }

// The pixel operators are compiled from jpeg.lisp and inlined at link time.
extern "C" int lispect_call_resize_pixel(int64_t,int64_t,int64_t,int64_t,int64_t,int64_t,int64_t*);
extern "C" int lispect_call_resize_wide(int64_t,int64_t,int64_t,int64_t,int64_t,int64_t,int64_t*);
namespace vision {
struct Crop {
    int x,y,w,h;
    bool rotate;

    void validate(const Image& im) const {
        if (w<=0 || h<=0 || x<0 || y<0 || x>im.width-w || y>im.height-h)
            die("JPEG crop outside image");
    }
    void blit(const Image& im,uint8_t* dst,int nx,int ny) const {
        int cols=rotate?h:w, rows=rotate?w:h;
        bool wide=cols>2LL*nx || rows>2LL*ny || (cols<=nx && rows<=ny) || cols<16;
        auto xs=samples(cols,nx,true,wide);
        auto ys=samples(rows,ny,false,wide);
        const uint8_t* base=im.pixels.data()+y*im.width+x+(rotate?w-1:0);
        int dx=rotate?im.width:1;
        int dy=rotate?-1:im.width;
        for (auto r:ys) {
            auto top=base+r.a*dy;
            auto bottom=base+r.b*dy;
            for (auto c:xs) {
                int a=c.a*dx,b=c.b*dx;
                int64_t pixel;
                if ((wide?lispect_call_resize_wide:lispect_call_resize_pixel)(
                        top[a],top[b],bottom[a],bottom[b],c.f,r.f,&pixel)) throw std::runtime_error("pixel contract");
                *dst++=pixel;
            }
        }
    }
};
} // namespace vision
static V p_jpeg_blit_mut(V source,V target,V offset,V vx,V vy,V vw,V vh,V rotate,V width,V height) {
    using namespace vision;
    auto& im=get<Pending>(source).get();
    auto& dest=get<Buffer>(target).pixels;
    int nx=integer(width), ny=integer(height);
    if (nx<=0 || ny<=0 || size_t(offset.n)>dest.size() || size_t(nx)*ny>dest.size()-offset.n)
        die("invalid JPEG blit destination");
    Crop crop{integer(vx),integer(vy),integer(vw),integer(vh),bool(rotate.n)};
    crop.validate(im);
    crop.blit(im,dest.data()+offset.n,nx,ny);
    return num(0);
}

// Validate all bounds on the caller. Workers touch only immutable image data,
// scalar stack-only interpolation code and disjoint, preallocated output planes.
static V p_jpeg_blit_batch_mut(V source,V target,V boxes,V width,V height) {
    using namespace vision;
    auto& im=get<Pending>(source).get();
    auto& dst=get<Buffer>(target).pixels;
    int nx=integer(width), ny=integer(height);
    size_t n=boxes.o->len;
    if (nx<=0 || ny<=0 || n>dst.size()/nx/ny) die("invalid JPEG batch destination");
    vector<Crop> crops;
    crops.reserve(n);
    for (size_t i=0; i<n; ++i) {
        auto row=boxes.o->items[i];
        if (row.o->len!=5) die("expected x y width height rotation");
        auto cell=[&](int k) { return integer(p_integer(p_tag(row.o->items[k]))); };
        int rotate=cell(4);
        if (rotate!=0 && rotate!=1) die("invalid JPEG rotation");
        Crop crop{cell(0),cell(1),cell(2),cell(3),bool(rotate)};
        crop.validate(im);
        crops.push_back(crop);
    }
    struct Work {
        const Image& im;
        const vector<Crop>& crops;
        uint8_t* dst;
        int width,height;
        vector<std::exception_ptr> errors;
    } work{im,crops,dst.data(),nx,ny,vector<std::exception_ptr>(n)};
    auto apply=[](void* data,size_t i) noexcept {
        auto& job=*static_cast<Work*>(data);
        try {
            job.crops[i].blit(job.im,job.dst+i*job.width*job.height,job.width,job.height);
        } catch (...) {
            job.errors[i]=std::current_exception();
        }
    };
    if (n<8) {
        for (size_t i=0; i<n; ++i) apply(&work,i);
    } else {
        dispatch_apply_f(n,DISPATCH_APPLY_AUTO,&work,apply);
    }
    for (auto& error:work.errors) if (error) std::rethrow_exception(error);
    return num(0);
}

namespace vision {
class MemoryReader final: public mx::io::Reader {
    string data;
    size_t cursor=0;
public:
    explicit MemoryReader(string bytes): data(std::move(bytes)) {}
    bool is_open() const override { return true; }
    bool good() const override { return true; }
    size_t tell() override { return cursor; }
    void seek(int64_t off,std::ios_base::seekdir how) override {
        size_t base=how==std::ios_base::beg?0:how==std::ios_base::end?data.size():cursor;
        if (off < -int64_t(base) || off>int64_t(data.size()-base)) die("invalid weights seek");
        cursor=base+off;
    }
    void read(char* dst,size_t n,size_t at) override {
        if (at>data.size() || n>data.size()-at) die("truncated weights");
        std::memcpy(dst,data.data()+at,n);
    }
    void read(char* dst,size_t n) override { read(dst,n,cursor); cursor+=n; }
    string label() const override { return "memory"; }
};
static V p_mlx_configure(V cache,V memory) {
    if (!mx::metal::is_available() || mx::default_device()!=mx::Device::gpu) die("Metal unavailable");
    if (cache.n<0 || memory.n<=0) die("invalid MLX limits");
    mx::set_cache_limit(cache.n);
    mx::set_memory_limit(memory.n);
    return num(0);
}
static V p_mx_load(V path,V sha) {
    auto bytes=std::make_shared<MemoryReader>(read_bytes(str(path),str(sha)));
    auto params=mx::load_safetensors(bytes).first;
    vector<array> weights;
    for (auto& [key,value]:params) weights.push_back(value);
    mx::eval(weights);
    return managed(std::move(params));
}
static V p_mx_weight(V w,V key) { return managed(get<Weights>(w).at(str(key))); }
static V p_mx_dim(V x,V i) { return num(tensor(x).shape(axis(tensor(x),i))); }
static V p_mx_reshape(V x,V s) { return managed(mx::reshape(tensor(x),shape(s))); }
static V p_mx_transpose(V x,V order) {
    auto dims=shape(order);
    return managed(mx::transpose(tensor(x),vector<int>(dims.begin(),dims.end())));
}
static V p_mx_broadcast(V x,V s) { return managed(mx::broadcast_to(tensor(x),shape(s))); }
static V p_mx_slice(V x,V dim,V lo,V hi) {
    auto& a=tensor(x);
    int i=axis(a,dim);
    auto end=a.shape();
    mx::Shape start(end.size(),0);
    if (lo.n<0 || hi.n<lo.n || hi.n>end[i]) die("invalid MLX slice");
    start[i]=lo.n; end[i]=hi.n;
    return managed(mx::slice(a,start,end));
}
static V p_mx_concat(V xs,V dim) {
    auto vs=tensors(xs);
    if (vs.empty()) die("empty MLX concatenate");
    return managed(mx::concatenate(vs,integer(dim)));
}
static V p_mx_add(V a,V b) { return managed(tensor(a)+tensor(b)); }
static V p_mx_addmm(V bias,V x,V w) { return managed(mx::addmm(tensor(bias),tensor(x),tensor(w))); }
static V p_mx_layer_norm(V x,V w,V b,V denominator) {
    return managed(mx::fast::layer_norm(tensor(x),tensor(w),tensor(b),ratio(num(1),denominator)));
}
// The closure itself owns the compiled trace. Its captures are already
// traced by Lispect's GC. Root the temporary argument during tracing.
using Trace = std::function<vector<array>(const vector<array>&)>;
static void free_trace(void* ptr) { delete static_cast<Trace*>(ptr); }
static V p_mx_compiled(V fn,V input) {
    if (!fn.o || !fn.o->code) die("expected a Lispect closure");
    if (!fn.o->payload) {
        fn.o->payload=new Trace(mx::compile([fn](const vector<array>& inputs) {
            auto* s=enter(2);
            s[0]=managed(inputs[0]);
            s[1]=fn.o->code(fn,s);
            auto out=tensor(s[1]);
            leave(s,num(0));
            return vector<array>{out};
        }));
        fn.o->release=free_trace;
    }
    if (fn.o->release!=free_trace) die("invalid MLX closure");
    auto& run=*static_cast<Trace*>(fn.o->payload);
    return managed(run({tensor(input)}).front());
}
static V p_mx_gelu(V x) {
    static auto fn=mx::compile([](const vector<array>& inputs){
        const auto& a=inputs.front();
        auto one=array(1,a.dtype());
        auto root=array(std::sqrt(2.f),a.dtype());
        return vector<array>{a*(one+mx::erf(a/root))/array(2,a.dtype())};
    },true);
    return managed(fn({tensor(x)}).front());
}
static V p_mx_conv2d(V x,V w,V h,V d) {
    if (h.n<=0 || d.n<=0) die("invalid convolution stride");
    return managed(mx::conv2d(tensor(x),tensor(w),{integer(h),integer(d)}));
}
static V sdpa(V q,V k,V v,V scale,std::optional<array> mask) {
    if (scale.n<=0) die("invalid attention divisor");
    return managed(mx::fast::scaled_dot_product_attention(tensor(q),tensor(k),tensor(v),
                   1.0/std::sqrt(scale.n),"",mask));
}
static V p_mx_sdpa(V q,V k,V v,V scale) { return sdpa(q,k,v,scale,{}); }
static V p_mx_masked_sdpa(V q,V k,V v,V scale,V mask) { return sdpa(q,k,v,scale,tensor(mask)); }
static V p_mx_contiguous(V x) { return managed(mx::contiguous(tensor(x))); }
// Construct a boolean mask only on explicit request. Existing SDPA
// calls retain the provided mask, shape, scale and evaluation order.
static array window_mask(V batch,V length,V width,V docs) {
    size_t count=lispect_window::elements(batch.n,length.n,width.n);
    if (p_length(docs).n!=batch.n*length.n) die("wrong document ID count");
    const int b=integer(batch), n=integer(length);
    vector<int64_t> ids(n);
    vector<uint8_t> mask(count);
    for (int k=0;k<b;++k) {
        for (auto& id:ids) {
            id=p_car(docs).n;
            docs=p_cdr(docs);
        }
        lispect_window::fill(ids,width.n,mask.data()+size_t(k)*n*n);
    }
    return array(mask.begin(),{b,1,n,n},mx::bool_);
}
static V p_mx_window_mask(V batch,V length,V width,V docs) {
    return managed(window_mask(batch,length,width,docs));
}
// Explicit float32 self-attention. Never substituted for the original
// SDPA: row reduction order and intermediate precision are observable.
// Packed rows contain a lower bound and an equality class, not a dense mask.
static array window_metal(const array& q,const array& k,const array& v,const array& rows) {
    static const auto kernel=mx::fast::metal_kernel(
        "lispect_window32", {"query","keys","vals","rows"},
        {"out"},R"(
          uint lane=thread_position_in_grid.x;
          uint i=thread_position_in_grid.y, plane=thread_position_in_grid.z;
          uint N=rows[0], heads=rows[1], grouping=rows[2];
          float scale=as_type<float>(rows[3]);
          uint row=plane*N+i;
          uint batchOffset=(plane/heads)*N, kvOffset=(plane/grouping)*N;
          uint lo=rows[4+2*(batchOffset+i)], id=rows[5+2*(batchOffset+i)];
          float qt[C], sum[C];
          for (int c=0;c<C;c++) {
              qt[c]=query[row*(32*C)+32*c+lane];
              sum[c]=0.0f;
          }
          float high=-INFINITY, normal=0.0f;
          for (uint j=lo;j<=i;++j) {
              if (rows[5+2*(batchOffset+j)]!=id) continue;
              uint col=kvOffset+j;
              float dot=0.0f;
              if (threads_per_simdgroup==32) {
                  for (int c=0;c<C;c++)
                      dot+=qt[c]*keys[col*(32*C)+32*c+lane];
                  dot=simd_sum(dot);
              } else {
                  for (int c=0;c<32*C;c++)
                      dot+=query[row*(32*C)+c]*keys[col*(32*C)+c];
              }
              float score=dot*scale;
              float fresh=max(high,score);
              // One rescaling factor is exp(0). Preserve inf-inf for
              // a newly nonfinite maximum instead of turning it into 1.
              float ratio=metal::precise::exp(-abs(score-high));
              float old=score>high ? ratio : 1.0f;
              float part=score>high ? (isfinite(score) ? 1.0f : score-fresh) : ratio;
              for (int c=0;c<C;c++)
                  sum[c]=sum[c]*old+part*vals[col*(32*C)+32*c+lane];
              normal=normal*old+part;
              high=fresh;
          }
          for (int c=0;c<C;c++)
              out[row*(32*C)+c*32+lane]=sum[c]/normal;
        )");
    int b=q.shape(0), heads=q.shape(1), n=q.shape(2), d=q.shape(3);
    return kernel({q,k,v,rows},
                  {q.shape()},{mx::float32},{32,n,b*heads},{32,1,1},
                  {{"C",d/32}},std::nullopt,false,mx::Device::gpu)[0];
}
static V p_mx_window_sdpa_f32(V query,V key,V value,V divisor,V width,V docs,V implementation) {
    auto& q=tensor(query);
    auto& k=tensor(key);
    auto& v=tensor(value);
    if (q.ndim()!=4 || k.ndim()!=4 || k.shape()!=v.shape() ||
        q.dtype()!=mx::float32 || k.dtype()!=mx::float32 || v.dtype()!=mx::float32)
        die("window attention requires rank-four f32 tensors");
    const int b=q.shape(0), h=q.shape(1), n=q.shape(2), d=q.shape(3);
    // All shader offsets are u32. All IDs have one entry per input
    // position. There is always a visible key at j=i in each row.
    size_t area=lispect_window::elements(b,n,width.n);
    if (k.shape(0)!=b || k.shape(2)!=n || k.shape(3)!=d || h<=0 || k.shape(1)<=0 ||
        h%k.shape(1) || (d!=32 && d!=64 && d!=128) || divisor.n!=d ||
        size_t(h)>UINT32_MAX/size_t(b)/size_t(n)/size_t(d) ||
        p_length(docs).n!=int64_t(b)*n)
        die("incompatible self-attention domain");
    const float scale=float(1.0/std::sqrt(divisor.n));
    const string backend=str(implementation);
    if (backend=="mlx") {
        // Use explicit float32 products and reductions as the dense
        // comparison. Cap the largest temporary before constructing it.
        if (area>134217728u/size_t(h)/size_t(d)) die("dense attention temporary too large");
        auto mask=window_mask(num(b),num(n),width,docs);
        auto keys=h==k.shape(1) ? k : mx::repeat(k,h/k.shape(1),1);
        auto vals=h==v.shape(1) ? v : mx::repeat(v,h/v.shape(1),1);
        auto dots=mx::sum(mx::expand_dims(q,3)*mx::expand_dims(keys,2),-1);
        auto weights=mx::softmax(mx::where(mask,dots*array(scale),array(-INFINITY)),-1,true);
        // A masked key contributes nothing even if its value is nonfinite.
        // Multiplying its original value by zero would let NaNs cross IDs.
        auto visible=mx::where(mx::expand_dims(mask,4),mx::expand_dims(vals,2),array(0.f));
        return managed(mx::sum(mx::expand_dims(weights,4)*visible,3));
    }
    if (backend!="metal") die("expected mlx or metal window attention");
    // One upload for the shape, scale and packed axes. The validated
    // q.size bound also bounds 4+2*b*n and the dispatch dimensions.
    vector<uint32_t> rows(4+size_t(b)*n*2);
    rows[0]=n; rows[1]=h; rows[2]=h/k.shape(1);
    std::memcpy(&rows[3],&scale,sizeof(scale));
    vector<int64_t> ids(n);
    for (int batch=0;batch<b;++batch) {
        for (auto& id:ids) {
            id=p_car(docs).n;
            docs=p_cdr(docs);
        }
        lispect_window::pack(ids,width.n,rows.data()+4+size_t(batch)*n*2);
    }
    return managed(window_metal(q,k,v,array(rows.begin(),{int(rows.size())},mx::uint32)));
}
static V p_mx_take(V a,V i,V d) {
    return managed(mx::take(tensor(a),tensor(i),axis(tensor(a),d)));
}
static V p_mx_argmax(V x,V d) { return managed(mx::argmax(tensor(x),axis(tensor(x),d))); }
static V p_mx_is_zero(V x) { return managed(tensor(x)==0); }
static V p_mx_cumsum(V x,V d) { return managed(mx::cumsum(tensor(x),axis(tensor(x),d))); }
static V p_mx_mask_and(V a,V b) { return managed(mx::logical_and(tensor(a),tensor(b))); }
static V p_mx_ones_bool(V dims) { return managed(mx::ones(shape(dims),mx::bool_)); }
static V p_mx_eye_mask(V size,V k) {
    return managed(mx::logical_not(mx::eye(integer(size),integer(size),integer(k),mx::bool_)));
}
static V p_mx_cast(V x,V t) { return managed(mx::astype(tensor(x),dtype(str(t)))); }
static V p_mx_offset(V x,V n,V d) {
    return managed(tensor(x)+array(float(ratio(n,d)),tensor(x).dtype()));
}
static V p_mx_divide(V x,V n,V d) {
    if (!n.n) die("zero divisor");
    return managed(tensor(x)/array(float(ratio(n,d)),tensor(x).dtype()));
}
static V p_mx_submit(V x) { mx::async_eval(tensor(x)); return num(0); }
static V p_mx_eval(V xs) {
    auto batch = tensors(xs);
    // Collect near the usual threshold while the device is busy. The
    // synchronizing eval below is required even when all roots were queued.
    if (used > threshold - threshold / 4 &&
        std::any_of(batch.begin(),batch.end(),[](const array& a){ return !a.is_available(); })) {
        mx::async_eval(batch);
        p_gc();
    }
    mx::eval(batch);
    return num(0);
}
static V p_mx_item(V x,V idx) {
    auto& a=tensor(x);
    if (size_t(idx.n)>=a.size() || !a.flags().row_contiguous) die("invalid flat tensor index");
    if (!a.is_available()) a.eval();
    if (a.dtype()==mx::uint32) return num(a.data<uint32_t>()[idx.n]);
    if (a.dtype()==mx::int32) return num(a.data<int32_t>()[idx.n]);
    if (a.dtype()==mx::uint8) return num(a.data<uint8_t>()[idx.n]);
    if (a.dtype()==mx::bool_) return num(a.data<bool>()[idx.n]);
    die("expected an integer tensor");
}
static V p_mx_float_bits(V x,V idx) {
    auto& a=tensor(x);
    if (size_t(idx.n)>=a.size() || !a.flags().row_contiguous) die("invalid flat tensor index");
    if (!a.is_available()) a.eval();
    if (a.dtype()==mx::float32) {
        uint32_t bits;
        std::memcpy(&bits,a.data<float>()+idx.n,sizeof(bits));
        return num(bits);
    }
    if (a.dtype()==mx::float16) {
        uint16_t bits;
        std::memcpy(&bits,a.data<mx::float16_t>()+idx.n,sizeof(bits));
        return num(bits);
    }
    die("expected a floating point tensor");
}
static V p_mx_active_bytes() { return num(mx::get_active_memory()); }
static V p_mx_peak_bytes() { return num(mx::get_peak_memory()); }
static V p_mx_reset_peak_mut() { mx::reset_peak_memory(); return num(0); }
static V p_mx_buffer(V type,V length) {
    if (length.n<0 || length.n>268435456) die("invalid buffer size");
    Buffer b{str(type),{},{}};
    if (b.type=="u8") b.pixels.resize(length.n);
    else if (b.type=="f32" || b.type=="f16") b.values.resize(length.n);
    else die("invalid buffer type");
    return managed(std::move(b));
}
static V p_mx_store_mut(V target,V i,V n,V d) {
    auto& b=get<Buffer>(target);
    if (b.type=="u8") {
        if (d.n!=1 || n.n<0 || n.n>255) die("invalid byte value");
        b.pixels.at(i.n)=n.n;
    } else b.values.at(i.n)=ratio(n,d);
    return num(0);
}
static V p_mx_copy_mut(V dest,V offset,V source,V start,V count) {
    auto& b=get<Buffer>(dest).values;
    auto& a=tensor(source);
    if (!a.flags().row_contiguous || size_t(offset.n)>b.size() || size_t(start.n)>a.size()
        || size_t(count.n)>b.size()-offset.n || size_t(count.n)>a.size()-start.n)
        die("invalid tensor copy");
    if (!a.is_available()) a.eval();
    if (a.dtype()==mx::float16)
        std::copy_n(a.data<mx::float16_t>()+start.n,count.n,b.begin()+offset.n);
    else if (a.dtype()==mx::float32)
        std::copy_n(a.data<float>()+start.n,count.n,b.begin()+offset.n);
    else die("expected a floating point tensor");
    return num(0);
}
static V p_mx_array(V source,V dims) {
    auto& b=get<Buffer>(source);
    auto s=shape(dims);
    size_t len=b.type=="u8"?b.pixels.size():b.values.size(), n=1;
    for (int d:s) {
        if (d<=0 || n>len/size_t(d)) die("invalid buffer shape");
        n*=d;
    }
    if (n!=len) die("buffer size mismatch");
    if (b.type=="u8") return managed(array(b.pixels.begin(),s,mx::uint8));
    return managed(array(b.values.begin(),s,dtype(b.type)));
}
} // namespace vision
using namespace vision;
