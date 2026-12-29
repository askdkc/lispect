; Generate a differential harness against the selected original bodies.
; This script is linked to the converter definitions. It runs only on the
; trusted, pinned source tree and uses the same AppKit enum declarations.
; Keep the optimized reversal tied to the complete checked fold.
(let ((seen (node "")))
  (each (nm-checked (cat3 (hp-memory-source) "\n" (hp-emacs-source))) (lambda ((d node)) unit
    (when (= (get d 1) "lp_sort_reverse")
      (assert (hp-reverse-fold? d))
      (assert (not (hp-reverse-fold? (add (copy d) (node "1")))))
      (let ((unguarded (copy d)))
        (set-at! unguarded 4 (node "0"))
        (assert (not (hp-reverse-fold? unguarded))))
      (set-tag! seen "yes"))))
  (assert (found seen)))
(let* ((dir (arg 0)) (ns (cc-source dir "nsterm.m"))
       (keys (cc-source dir "keyboard.c")) (lh (cc-source dir "lisp.h"))
       (hash (cc-routine (cc-source dir "xdisp.c") "\nrow_hash (struct glyph_row *row)"))
       (process-source (cc-source (arg 1) "process.c")))
  (print "#import <Cocoa/Cocoa.h>
#include <assert.h>
#include <sys/select.h>
#include \"lispect-core.h\"
#define ARRAYELTS(x) (sizeof(x)/sizeof((x)[0]))
enum {ctrl_modifier=0x4000000, shift_modifier=0x2000000};
extern uint64_t rt_lp_ns_key(uint64_t);
extern uint64_t rt_lp_ctrl(uint64_t);
extern uint64_t rt_lp_scroller(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t rt_lp_fullscreen(uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t rt_lp_glyph_step(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t rt_lp_dead(uint64_t,uint64_t);
extern uint64_t rt_lp_fixnums(uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t rt_lp_fd_active(uint64_t,uint64_t,uint64_t);
static int ASCII_CHAR_P(intmax_t c) {")
  (print (cc-routine lh "\nASCII_CHAR_P (intmax_t c)"))
  (print "}\nstatic int orig_ctrl(int c) {")
  (print (cc-routine keys "\nmake_ctrl_char (int c)"))
  (print "}\nstatic unsigned convert_ns_to_X_keysym[] = {")
  (print (cc-between ns "static unsigned convert_ns_to_X_keysym[] =\n{" "};"))
  (print "};\nstatic unsigned orig_key(unsigned code){")
  (print (cc-routine ns "\nns_convert_key (unsigned code)"))
  (print "}\nstatic int orig_scroll(int em_position,int em_portion,int em_whole,int position,int portion,int whole){")
  (print (cc-routine ns "- (int) checkSamePosition: (int) position portion: (int) portion"))
  (print "}
enum {LEFT_MARGIN_AREA=0,LAST_AREA=3};
struct glyph {union {unsigned val;} u; unsigned face_id,padding_p,type;};
struct glyph_row {struct glyph glyphs[3][13]; int used[3];};
static unsigned orig_hash(struct glyph_row *row){")
  (print hash)
  (print "}\nstatic int lp_next_ready(const fd_set *set,int start){")
  (print (cc-routine process-source "\nlp_next_ready (const fd_set *set, int start)"))
  (print "}")
  (print (read-file "bench/emacs/core/spans.c"))
  (print "static ptrdiff_t lp_slide (struct buffer_text *text, ptrdiff_t target, bool growing, bool multibyte) {")
  (print (cc-routine (cc-source (arg 1) "insdel.c") "\nlp_slide (struct buffer_text *text"))
  (print "}
static uint64_t seed=123;
static uint64_t value(void){seed=seed*6364136223846793005ULL+1;return seed^(seed>>29);}
typedef int64_t EMACS_INT;
#define eabs(x) ((x) < 0 ? -(x) : (x))")
  (each (read-all "syntax.c floatfns.c image.c") (lambda ((file node)) unit
    (let ((src (cc-source dir (tag file))))
      (print (cc-family-src src (tag file)))
      (each (read-all (cc-family src (tag file) false)) (lambda ((d node)) unit
        (let ((types (node "")))
          (each (at d 2) (lambda ((p node)) unit (put types "uint64_t")))
          (print (cat4 "extern uint64_t rt_" (get d 1) "(" (cat (join types ",") ");")))))))))
  (print (read-file "bench/emacs/core/scalar-check.c"))
  (print "int main(void) {
  check_families ();
  check_spans ();
  for(unsigned i=0;i<65536;i++) {
    for(unsigned j=0;j<2;j++) {
      unsigned k=i|(j?NSEventModifierFlagNumericPad:0);
      assert(orig_key(k)==rt_lp_ns_key(k) && orig_key(k)==lp_ns_key(k));
    }
    int c=i-32768;
    assert(orig_ctrl(c)==(int)rt_lp_ctrl(c) && orig_ctrl(c)==(int)lp_ctrl(c));
    unsigned n=i%65; uint64_t marks=value(), mask=0;
    for(unsigned bit=0;bit<n;bit++) if(!((marks>>bit)&1)) mask|=1ULL<<bit;
    assert(mask==rt_lp_dead(marks,n) && mask==lp_dead(marks,n));
    uint64_t a=value(),b=value(),d=value(),e=value();
    int four=(a&3)==2 && (b&3)==2 && (d&3)==2 && (e&3)==2;
    assert(four==lp_fixnums(a,b,d,e) && four==rt_lp_fixnums(a,b,d,e));
    int same=orig_scroll(2,3,4,i%4,(i/4)%5,(i/20)%6);
    assert(same==rt_lp_scroller(2,3,4,i%4,(i/4)%5,(i/20)%6));
    unsigned expected=(i&1)?((i&NSWindowStyleMaskFullScreen)!=0):((i&2)!=0);
    assert(expected==rt_lp_fullscreen(i&1,i&2,i,NSWindowStyleMaskFullScreen));
  }
  for(int i=0;i<4096;i++){
    struct glyph_row r;
    uint32_t h=0;
    for(int j=0;j<3;j++){
      r.used[j]=value()%14;
      for(int k=0;k<r.used[j];k++){
        struct glyph *g=&r.glyphs[j][k];
        g->u.val=value();g->face_id=value()%65536;g->padding_p=value()&1;g->type=value()%8;
        uint32_t t=rt_lp_glyph_step(h,g->u.val,g->face_id,g->padding_p,g->type);
        h=lp_glyph_step(h,g->u.val,g->face_id,g->padding_p,g->type);
        assert(t==h);
      }
    }
    assert(h==orig_hash(&r));
  }
  for(int n=0;n<=FD_SETSIZE;n++){
    fd_set a,b; FD_ZERO(&a); FD_ZERO(&b);
    for(int i=0;i<FD_SETSIZE;i++){
      if(value()%137==0)FD_SET(i,&a);
      if(value()%145==0)FD_SET(i,&b);
    }
    int actual=0, expected=0, next=lp_next_ready(&a,0);
    for(int i=0;i<FD_SETSIZE;i++) {
      if(FD_ISSET(i,&a)){assert(i==next);next=lp_next_ready(&a,i+1);}
      if(i<n && (FD_ISSET(i,&a)||FD_ISSET(i,&b)))expected=1;
    }
    assert(next==FD_SETSIZE);
    for(int i=0;i<n;i+=32){
      uint32_t r=a.fds_bits[i/32],w=b.fds_bits[i/32];
      assert(rt_lp_fd_active(r,w,n-i)==lp_fd_active(r,w,n-i));
      actual |= !!lp_fd_active(r,w,n-i);
    }
    assert(actual==expected);
  }
  puts(\"131072 keycodes, 65536 control keys, bitmaps, 4096 glyph rows and every Darwin fd limit passed\");
  return 0;
}"))
