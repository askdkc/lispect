; Machine-checked preservation obligations for the structured backend.
; SMT variables are arbitrary. Check each premise is realizable before
; asking for a counterexample. Solver errors, unknown, or vacuity are fatal.
(defun around ((a str) (x str) (b str)) str (cat a (cat x b)))
(defun require-answer ((name str) (query str) (expected str)) unit
  (let ((answer (z3-query (cat "(set-option :timeout 5000)\n" query))))
    (if (= answer expected)
      (print (cat "proved " name))
      (error (around name " expected sat premises and no counterexample, got " answer)))))
(defun lemma ((name str) (defs str) (pre str) (conclusion str)) unit
  (require-answer name
    (cat defs (cat (around "\n(assert " pre ")\n(check-sat)\n")
                   (around "(assert (not " conclusion "))\n(check-sat-using (then simplify solve-eqs (using-params simplify :som true) smt))\n")))
    "sat\nunsat\n"))

; V is an abstract typed value. The world contains heap and trace, passed
; through each event. Slots below k represent all caller-owned values.
(defun frames () str
  "(declare-sort V 0)
   (define-sort Frame () (Array Int V))
   (declare-const s Frame) (declare-const k Int) (declare-const stop Int)
   (declare-const i Int) (declare-const v V) (declare-const zero V)
   (declare-const guard Bool) (declare-const other V)
   (define-fun get ((f Frame) (j Int)) V (select f j))
   (define-fun save ((f Frame) (j Int) (x V)) Frame (store f j x))
   (define-fun clear-one ((j Int)) V
     (ite (and (<= k j) (< j stop)) zero (get s j)))")
(defun frame-laws () unit
  (let ((f (frames)))
    (lemma "frame/fresh write and caller prefix" f "(and (<= 0 i) (< i k))"
      "(and (= (get (save s k v) k) v) (= (get (save s k v) i) (get s i)))")
    (lemma "frame/clear exactly the released interval" f "(and (<= 0 k) (<= k stop))"
      "(and (=> (or (< i k) (>= i stop)) (= (clear-one i) (get s i)))
            (=> (and (<= k i) (< i stop)) (= (clear-one i) zero)))")
    (lemma "frame/selected branch result" f "true"
      "(= (get (ite guard (save s k v) (save s k other)) k) (ite guard v other))")
    (lemma "frame/result survives scope exit" f "(and (<= 0 i) (< i k) (<= k stop))"
      "(= (ite (and (<= k i) (< i stop)) zero (get (save s i v) i)) v)")
    (lemma "frame/parallel arguments read before overwrite"
      (cat f "(declare-const j Int)
        (define-fun swap () Frame (save (save s i (get s j)) j (get s i)))")
      "(distinct i j)" "(and (= (get swap i) (get s j)) (= (get swap j) (get s i)))")
    ; The range [k,stop) holds the staged arguments. The destination starts
    ; at or beyond stop, so clearing the scratch slots cannot erase it.
    (lemma "frame/tail argument survives scratch clear"
      (cat f "(declare-const base Int)
        (define-fun next ((j Int)) V
          (ite (and (<= base j) (< j (+ base (- stop k))))
               (get s (+ k (- j base))) (get s j)))
        (define-fun resume ((j Int)) V
          (ite (and (<= 0 j) (< j stop)) zero (next j)))")
      "(and (<= 0 k) (<= stop base) (<= 0 i) (< i (- stop k)))"
      "(= (resume (+ base i)) (get s (+ k i)))")
    (lemma "frame/closure capture vector extension"
      (cat f "(declare-const captures Frame) (declare-const from (Array Int Int))
        (define-fun c1 () Frame (save captures k (get s (select from k))))")
      "(and (<= 0 i) (<= i k)
            (=> (< i k) (= (get captures i) (get s (select from i)))))"
      "(= (get c1 i) (get s (select from i)))")))

; A finite observation is success, error, or a suspended computation after
; a finite prefix. The last case lets a diverging child expose earlier I/O.
; A context consumes a child's result only on success. The two continuations
; use different representations for the value returned by a child.
(defun control-laws () unit
  (let ((d (cat (frames)
    "(declare-datatypes () ((Status ok fail more)))
     (declare-sort World 0)
     (declare-datatypes () ((Obs (obs (status Status) (value V) (world World)))))
     (declare-const child Obs) (declare-const alt Obs)
     (declare-fun next (World V) Obs)
     (declare-const j Int)
     (define-fun bind ((x Obs)) Obs
       (ite (= (status x) ok) (next (world x) (value x)) x))
     (define-fun resume ((x Obs) (file Frame) (loc Int)) Obs
       (ite (= (status x) ok) (next (world x) (get file loc)) x))")))
    (lemma "control/bind, abort and suspension" d "true"
      "(= (bind child) (resume child (save s k (value child)) k))")
    (lemma "control/branch join under arbitrary continuation" d "true"
      "(= (bind (ite guard child alt))
          (ite guard (resume child (save s k (value child)) k)
                     (resume alt (save s k (value alt)) k)))")
    (lemma "control/while guard, break and body"
      (cat d "(define-fun exit () Obs (obs ok zero (world child)))")
      "true"
      "(= (ite (= (status child) ok) (ite guard (bind alt) exit) child)
          (ite (not (= (status child) ok)) child
            (ite (not guard) exit (resume alt (save s k (value alt)) k))))")
    (lemma "control/short circuit skips effectful operand" d "true"
      "(= (bind (ite guard alt child))
          (resume (ite guard alt child)
            (ite guard (save s k (value alt)) (save s k (value child))) k))")
    (lemma "control/call return pops frame without touching caller"
      d "(and (<= 0 i) (< i k))"
      "(and (= (get (save s k (value child)) i) (get s i))
            (= (bind child) (resume child (save s i (value child)) i)))")))

; Prove chunk concatenation by induction on the length of a suffix.
; prefix is the sequential result before this chunk. The step permits
; either operand order in the source. Bit-vector operations include wrap.
(defun reductions ((op str) (identity str)) unit
  (let* ((defs (cat
    "(define-sort Word () (_ BitVec 64))
     (declare-const prefix Word) (declare-const part Word)
     (declare-const x Word) (declare-const sequential Word)
     
     (define-fun combine ((a Word) (b Word)) Word "
    (around "(" op " a b))"))))
    (lemma (cat op "/empty chunk") defs "true"
      (around "(= (combine prefix " identity ") prefix)"))
    (lemma (cat op "/extend chunk") defs "(= sequential (combine prefix part))"
      "(and (= (combine x sequential) (combine prefix (combine x part)))
            (= (combine sequential x) (combine prefix (combine part x))))")))
; The series encoder halves one factor before multiplication. Prove its
; two parity cases by induction in the word ring, with arbitrary seed,
; lower bound, slope and offset. The last nonempty trip count fits u64.
(defun series-laws () unit
  (let ((d "(define-sort W () (_ BitVec 64))
            (declare-const lo W) (declare-const a W) (declare-const b W)
            (declare-const seed W) (declare-const k W)
            (define-fun one () W (_ bv1 64))
            (define-fun even ((j W)) W (bvadd j j))
            (define-fun odd ((j W)) W (bvadd (even j) one))
            (define-fun total ((n W) (tri W)) W
              (bvadd seed (bvadd (bvmul a (bvadd (bvmul n lo) tri)) (bvmul n b))))
            (define-fun e ((j W)) W (total (even j) (bvmul j (bvsub (even j) one))))
            (define-fun o ((j W)) W (total (odd j) (bvmul j (odd j))))
            (define-fun step ((s W) (n W)) W (bvadd s (bvadd (bvmul a (bvadd lo n)) b)))"))
    (lemma "series/empty" d "true" "(= (e (_ bv0 64)) seed)")
    (lemma "series/even to odd" d "true" "(= (step (e k) (even k)) (o k))")
    (lemma "series/odd to even" d "true" "(= (step (o k) (odd k)) (e (bvadd k one)))")))
; For an unsigned half-open range, m is the number of indices below p.
; The triangular term follows series-laws with slope one. Check both
; the clamping step and the correction in the wrapping word ring.
(defun distance-laws () unit
  (let* ((d "(define-sort W () (_ BitVec 64))
             (declare-const lo W) (declare-const hi W) (declare-const p W)
             (declare-const n W) (declare-const k W) (declare-const tri W) (declare-const seed W)
             (define-fun z () W (_ bv0 64))
             (define-fun u () W (_ bv1 64))
             (define-fun d () W (bvsub p lo))
             (define-fun count ((end W)) W
               (ite (bvugt p end) (bvsub end lo) (ite (bvult p lo) z d)))
             (define-fun total ((len W) (prefix W) (pairs W)) W
               (bvadd seed (bvsub pairs (bvmul len d))
                      (bvmul prefix (bvadd (bvsub (bvadd d d) prefix) u))))")
         (valid "(and (bvule lo hi) (bvult hi #xffffffffffffffff))"))
    (lemma "distance/empty" d "true" "(and (= (count lo) z) (= (total z z z) seed))")
    (lemma "distance/clamp" d valid
      "(ite (bvult hi p)
          (and (= (count hi) (bvsub hi lo)) (= (count (bvadd hi u)) (bvadd (count hi) u)))
          (= (count (bvadd hi u)) (count hi)))")
    (lemma "distance/below pivot" d "true"
      "(= (total (bvadd n u) (bvadd n u) (bvadd tri n))
          (bvadd (total n n tri) (bvsub p (bvadd lo n))))")
    (lemma "distance/at or above pivot" d "true"
      "(= (total (bvadd n u) k (bvadd tri n))
          (bvadd (total n k tri) (bvsub (bvadd lo n) p)))")))
; Let p(j) be the contribution at lo+j. Its four coefficients are
; arbitrary words. Split n=4k+r so both halvings are explicit polynomials.
(defun polynomial-laws () unit
  (let ((d "(define-sort W () (_ BitVec 64))
    (declare-const a W) (declare-const b W) (declare-const c W) (declare-const d W)
    (declare-const seed W) (declare-const k W)
    (define-fun z () W (_ bv0 64))
    (define-fun u () W (_ bv1 64))
    (define-fun two () W (_ bv2 64))
    (define-fun third () W #xaaaaaaaaaaaaaaab)
    (define-fun p ((j W)) W
      (bvadd a (bvmul j (bvadd b (bvmul j (bvadd c (bvmul j d)))))))
    (define-fun f ((j W)) W (bvsub (p (bvadd j u)) (p j)))
    (define-fun g ((j W)) W (bvsub (f (bvadd j u)) (f j)))
    (define-fun total ((n W) (half W) (odd W) (tri-half W)) W
      (let ((c2 (bvmul half odd)))
        (let ((c3 (bvmul c2 (bvsub n two) third))
              (c4 (bvmul tri-half odd (bvsub odd two) third)))
          (bvadd seed (bvmul n (p z)) (bvmul c2 (f z)) (bvmul c3 (g z))
                 (bvmul c4 (bvsub (g u) (g z)))))))
    (define-fun h ((j W)) W (bvadd j j))
    (define-fun n ((j W)) W (h (h j)))
    (define-fun s0 ((j W)) W
      (total (n j) (h j) (bvsub (n j) u) (bvmul j (bvsub (h j) u))))
    (define-fun s1 ((j W)) W
      (total (bvadd (n j) u) (h j) (bvadd (n j) u) (bvmul j (bvsub (h j) u))))
    (define-fun s2 ((j W)) W
      (total (bvadd (n j) two) (bvadd (h j) u) (bvadd (n j) u) (bvmul j (bvadd (h j) u))))
    (define-fun s3 ((j W)) W
      (total (bvadd (n j) two u) (bvadd (h j) u) (bvadd (n j) two u) (bvmul j (bvadd (h j) u))))"))
    (lemma "polynomial/empty" d "true" "(= (s0 z) seed)")
    (lemma "polynomial/4k" d "true" "(= (bvadd (s0 k) (p (n k))) (s1 k))")
    (lemma "polynomial/4k+1" d "true" "(= (bvadd (s1 k) (p (bvadd (n k) u))) (s2 k))")
    (lemma "polynomial/4k+2" d "true" "(= (bvadd (s2 k) (p (bvadd (n k) two))) (s3 k))")
    (lemma "polynomial/4k+3" d "true" "(= (bvadd (s3 k) (p (bvadd (n k) two u))) (s0 (bvadd k u)))")))
(defun partition-laws () unit
  (let* ((d "(declare-const n Int) (declare-const count Int)
             (declare-const q Int) (declare-const r Int) (declare-const j Int)
             (declare-const lo Int) (declare-const hi Int) (declare-const jobs Int) (declare-const grain Int)
             (define-fun cut ((i Int)) Int (ite (= i count) hi (+ lo (* i q))))")
         (bounds "(and (< lo hi) (= n (- hi lo))
              (<= 1 count) (<= count n)
              (= n (+ (* count q) r)) (<= 0 r) (< r count))"))
    (lemma "partition/worker count including short ranges" d
      "(and (or (= grain 16384) (= grain 262144)) (> n 0) (<= 1 jobs) (<= jobs 64)
            (= count (ite (< (div n grain) jobs)
                    (ite (< n grain) 1 (div n grain)) jobs)))"
      "(and (<= 1 count) (<= count jobs) (<= count n))")
    (lemma "partition/stride and remainder" d
      "(and (<= 1 count) (<= count n) (= q (div n count)) (= r (mod n count)))"
      "(and (= n (+ (* count q) r)) (<= 0 r) (< r count))")
    (lemma "partition/positive quotient and endpoints" d bounds
      "(and (>= q 1) (= (cut 0) lo) (= (cut count) hi))")
    (lemma "partition/consecutive nonempty subintervals" d
      (around "(and " bounds " (<= 0 j) (< j count) (>= q 1))")
      "(and (<= lo (cut j)) (< (cut j) (cut (+ j 1))) (<= (cut (+ j 1)) hi)
            (= (cut j) (+ lo (* j q)))
            (= (cut (+ j 1)) (ite (= (+ j 1) count) hi (+ (cut j) q))))")
    (lemma "partition/modular signed crossing"
      "(define-sort W () (_ BitVec 64)) (declare-const l W) (declare-const h W)
       (declare-const delta W) (define-fun diff () W (bvsub h l))"
      "(and (bvslt l h) (bvule delta diff))"
      "(and (bvsgt (bvadd l (_ bv1 64)) l) (bvugt diff (_ bv0 64))
            (bvsle l (bvadd l delta)) (bvsle (bvadd l delta) h)
            (= (bvadd l diff) h))")))


; GC invariant over an arbitrary finite heap, encoded using a pointwise
; argument for arbitrary objects u and v. edge includes the label field,
; every occupied child, list tail and closure environment cell.
; H is any root-containing successor-closed set, not an assumed answer.
(defun colours () str
  "(declare-sort Obj 0)
   (declare-fun root (Obj) Bool)
   (declare-fun marked (Obj) Bool)
   (declare-fun gray (Obj) Bool)
   (declare-fun edge (Obj Obj) Bool)
   (declare-fun H (Obj) Bool)
   (declare-const u Obj) (declare-const v Obj) (declare-const x Obj)
   (define-fun black ((i Obj)) Bool (and (marked i) (not (gray i))))
   (define-fun m1 ((i Obj)) Bool (or (marked i) (edge x i)))
   (define-fun g1 ((i Obj)) Bool
     (and (not (= i x)) (or (gray i) (and (edge x i) (not (marked i))))))
   (define-fun b1 ((i Obj)) Bool (and (m1 i) (not (g1 i))))
   (define-fun inv ((a Obj) (b Obj)) Bool
     (and (=> (root a) (marked a))
          (=> (gray a) (marked a))
          (=> (marked a) (H a))
          (=> (and (black a) (edge a b)) (marked b))))")
(defun collector-laws () unit
  (let* ((d (colours))
         (scan "(and (inv x v) (gray x) (inv u v) (=> (and (H x) (edge x u)) (H u)))"))
    (lemma "gc/seed from roots" d "(=> (root u) (H u))"
      "(let ((m (root u)) (g (root u)))
        (and (=> (root u) m) (=> g m) (=> m (H u))
             (not (and m (not g)))))")
    (lemma "gc/shading a root or child is idempotent"
      (cat d "(define-fun shadeM ((a Obj)) Bool (or (marked a) (= x a)))
              (define-fun shadeG ((a Obj)) Bool (or (gray a) (and (= x a) (not (marked a)))))")
      "(and (inv u v) (H x))"
      "(and (=> (shadeG u) (shadeM u)) (=> (shadeM u) (H u))
            (= (shadeG u) (or (shadeG u) (and (= x u) (not (shadeM u)))))
            (= (and (shadeM u) (not (shadeG u))) (black u)))")
    (lemma "gc/scan preserves tricolour invariant including cycles" d scan
      "(and (=> (root u) (m1 u)) (=> (g1 u) (m1 u)) (=> (m1 u) (H u))
            (=> (and (b1 u) (edge u v)) (m1 v)))")
    (lemma "gc/each scan blackens exactly one new object" d scan
      "(and (not (black x)) (b1 x) (= (b1 u) (or (= u x) (black u))))")
    (lemma "gc/empty gray set implies least closed marking" d
      "(and (inv u v) (not (gray u)))"
      "(and (=> (root u) (marked u)) (=> (and (marked u) (edge u v)) (marked v))
            (=> (marked u) (H u)))")
    (lemma "gc/reachability induction base" d "(and (inv u v) (root u))" "(marked u)")
    (lemma "gc/reachability induction step" d
      "(and (inv u v) (not (gray u)) (marked u) (edge u v))" "(marked v)")
    (lemma "gc/sweep retains graph contents and identity"
      (cat d "(declare-sort Data 0) (declare-fun data (Obj) Data)
        (declare-const freed Data) (declare-fun visited (Obj) Bool)
        (define-fun keep ((i Obj)) Bool (or (not (visited i)) (marked i)))
        (define-fun after ((i Obj)) Data (ite (keep i) (data i) freed))")
      "(and (inv u v) (not (gray u)) (marked u))"
      "(and (keep u) (= (after u) (data u))
         (=> (edge u v) (and (keep v) (= (after v) (data v))))
         (=> (and (visited v) (not (marked v))) (not (keep v))))")
    (lemma "gc/unlinking a dead node preserves the next link"
      "(declare-sort Addr 0) (declare-const prev Addr) (declare-const dead Addr)
       (declare-const node Addr) (declare-const links (Array Addr Addr))
       (define-fun new () (Array Addr Addr) (store links prev (select links dead)))"
      "(and (distinct prev dead) (= (select links prev) dead)
            (distinct (select links dead) dead) (distinct prev node))"
      "(and (distinct (select new prev) dead)
            (= (select new prev) (select links dead))
            (= (select new node) (select links node)))")
    (lemma "gc/root-stack capacity without unsigned wrap"
      "(declare-const top Int) (declare-const n Int)"
      "(and (<= 0 top) (<= top 1048576) (<= 0 n) (<= n (- 1048576 top)))"
      "(and (<= top (+ top n)) (<= (+ top n) 1048576) (= (- (+ top n) n) top))")))

; Byte-stream refinement. The source holds the logical trace. The target
; may split it between committed bytes and a pending stdio buffer. A
; synchronous child starts only after a successful flush of that buffer.
(defun io-laws () unit
  (let* ((d "(declare-const trace String) (declare-const sent String)
             (declare-const pending String) (declare-const msg String)
             (declare-const child String) (declare-const response String)
             (declare-const flushed Bool) (declare-const success Bool)
             (define-fun commit () String (str.++ sent pending))")
         (rel "(= trace (str.++ sent pending))"))
    (lemma "io/write extends logical trace" d rel
      "(= (str.++ trace msg) (str.++ sent (str.++ pending msg)))")
    (lemma "io/print newline preserves order" d rel
      "(= (str.++ trace msg (str.from_code 10))
          (str.++ sent (str.++ pending msg) (str.from_code 10)))")
    (lemma "io/flush then child, including partial write failure"
      (cat d "(declare-const k Int)
              (define-fun partial () String (str.++ sent (str.substr pending 0 k)))
              (define-fun observed () String (ite flushed (str.++ commit child) partial))
              (define-fun code () Int (ite flushed (ite success 0 2) 1))")
      "(and (= trace commit) (<= 0 k) (<= k (str.len pending)))"
      "(and (=> flushed (= observed (str.++ trace child)))
            (=> (not flushed) (and (= code 1) (str.prefixof observed trace)))
            (= (= code 0) (and flushed success)))")
    (lemma "io/rejected build retains the old artifact"
      (cat d "(declare-const old String) (declare-const new String)
              (declare-const same-file Bool) (declare-const linked Bool)
              (declare-const renamed Bool)
              (define-fun dst () String
                (ite same-file old (ite linked (ite renamed new old) old)))")
      "true"
      "(= dst (ite (and (not same-file) linked renamed) new old))")
    (lemma "io/equal requests at equal trace prefixes get coupled replies"
      (cat d "(declare-sort Reply 0)
              (declare-fun environment (String String) Reply)
              (declare-const targetRequest String)")
      "(and (= trace commit) (= targetRequest msg))"
      "(= (environment trace msg) (environment commit targetRequest))")))

; Byte sequences here count octets, not Unicode scalars. The encoder
; separately checks all 256 pieces and the packed read-only descriptors.
(defun byte-map-laws () unit
  (let ((defs "(define-sort Bytes () (Seq (_ BitVec 8)))
                (declare-const keep Bytes) (declare-const written Bytes)
                (declare-const part Bytes) (declare-const tail Bytes)"))
    (lemma "byte-map/initial empty prefix" defs
           "(= written (as seq.empty Bytes))"
           "(= (seq.++ written tail) tail)")
    (lemma "byte-map/append preserves order and prior alias" defs
           "(and (= keep written) (<= (seq.len part) 255))"
           "(and (= (seq.++ keep (seq.++ part tail)) (seq.++ (seq.++ written part) tail))
                 (= (seq.len (seq.++ written part)) (+ (seq.len keep) (seq.len part)))
                 (= (seq.extract (seq.++ written part) 0 (seq.len keep)) keep))"))
  (let ((d "(declare-const n Int) (declare-const i Int)
            (declare-const used Int) (declare-const k Int)
            (declare-const capacity Int)"))
    (lemma "byte-map/size and header cannot wrap" d
      "(and (<= 0 i) (< i n) (<= n 36170086419038336)
            (<= 0 used) (<= used (* 255 i)) (<= 0 k) (<= k 255))"
      "(and (<= (+ used k) (* 255 (+ i 1))) (<= (+ used k 97) 9223372036854775807))")
    (lemma "byte-map/remaining capacity before stores" d
      "(and (<= 0 used) (<= used capacity) (<= capacity 9223372036854775710)
            (<= 0 k) (<= k 255))"
      "(and (= (<= k (- capacity used)) (<= (+ used k) capacity))
            (=> (<= k (- capacity used)) (= (- (- capacity used) k) (- capacity (+ used k))))
            (=> (< (- capacity used) k) (> (+ used k) capacity)))")))

(defun private-transfer-laws () unit
  (let* ((d "(define-sort Bytes () (Array Int (_ BitVec 8)))
             (declare-const old Bytes) (declare-const word Bytes)
             (declare-const s Int) (declare-const d Int) (declare-const n Int) (declare-const p Int)
             (define-fun contains ((base Int) (i Int)) Bool (and (<= base i) (< i (+ base n))))
             (define-fun initialized ((i Int)) (_ BitVec 8)
               (ite (contains s i) (select word (- i s)) (select old i)))
             (define-fun copied ((i Int)) (_ BitVec 8)
               (ite (contains d i) (initialized (+ s (- i d))) (initialized i)))
             (define-fun forwarded ((i Int)) (_ BitVec 8)
               (ite (contains d i) (select word (- i d)) (initialized i)))")
         (pre "(and (or (= n 4) (= n 8)) (or (<= (+ s n) d) (<= (+ d n) s)))"))
    (lemma "copy/full-width scalar store equals every copied byte" d pre
           "(= (copied p) (forwarded p))")
    (lemma "copy/disjoint source and other storage retained" d pre
           "(and (=> (contains s p) (= (forwarded p) (select word (- p s))))
                 (=> (and (not (contains s p)) (not (contains d p))) (= (forwarded p) (select old p))))")))

(defun mask-laws () unit
  (let* ((d "(set-logic QF_LIA)
             (declare-const p Int) (declare-const s Int) (declare-const i Int) (declare-const w Int)
             (define-fun lo ((k Int)) Int (ite (< k (- w 1)) 0 (- k (- w 1))))")
         (domain "(and (<= 0 p) (< p s) (<= s i) (> w 0))"))
    (lemma "mask/earlier run outside the whole causal window" d domain
      "(=> (>= (- s p) w) (< p (lo i)))")
    (lemma "mask/reappearing ID needs the previous run" d domain
      "(=> (< (- s p) w) (and (<= (lo s) p) (<= p s)))")))

; Loop-independent laws for the two byte and word reduction schedules.
; Integer addition and multiplication are in the wrapping word ring.
(defun vector-reduction-laws () unit
  (let ((d "(define-sort W () (_ BitVec 64))
            (declare-const a W) (declare-const b W) (declare-const x W)
            (declare-const j W) (declare-const c W) (declare-const d W)
            (define-fun two () W (_ bv2 64))
            (define-fun eight () W (_ bv8 64))
            (define-fun total ((p W) (s W)) W (bvsub (bvmul eight s) (bvmul j p)))
            (define-fun suffix () W (bvadd d (bvadd c d) (bvadd b c d)))
            (define-fun w ((i W) (off W)) W (bvadd (bvmul two i) off))"))
    ; The previous prefix contributes to all eight rows. A new word
    ; in lane j contributes exactly to the last 8-j rows.
    (lemma "prefix/zero" d "true" "(= (total (_ bv0 64) (_ bv0 64)) (_ bv0 64))")
    (lemma "prefix/advance one block" d "(bvult j eight)"
      "(= (total (bvadd a x) (bvadd b a x))
          (bvadd (total a b) (bvmul eight a) (bvmul (bvsub eight j) x)))")
    (lemma "prefix/even and odd lane weights" d "(bvult j two)"
      "(= (bvadd (bvmul two suffix) (bvmul j (bvadd a b c d)))
          (bvadd (bvmul j a) (bvmul (w (_ bv1 64) j) b) (bvmul (w two j) c)
                 (bvmul (w (_ bv3 64) j) d)))"))
  (let ((d "(define-sort B () (_ BitVec 8))
            (declare-const x B) (declare-const y B) (declare-const tail B)
            (declare-const r (_ BitVec 64))
            (define-fun low ((n (_ BitVec 64))) B ((_ extract 7 0) n))
            (define-fun h ((n (_ BitVec 64)) (s (_ BitVec 64))) (_ BitVec 64)
              (bvand n (bvlshr n s)))"))
    (lemma "byte-and/absorbing zero" d "(= (ite (bvult x y) x y) #x00)"
      "(= (bvand x y tail) #x00)")
    (lemma "byte-and/horizontal reduction" d "true"
      "(= (low (h (h (h r (_ bv32 64)) (_ bv16 64)) (_ bv8 64)))
          (bvand ((_ extract 7 0) r) ((_ extract 15 8) r) ((_ extract 23 16) r)
                 ((_ extract 31 24) r) ((_ extract 39 32) r) ((_ extract 47 40) r)
                 ((_ extract 55 48) r) ((_ extract 63 56) r)))")))

; Ordinary wrapping W and X instructions. d has a single set bit.
; The emitter checks that its TST clears just this bit, and that the
; unshifted and shifted points correspond to both original compares.
(defun conditional-laws ((bits str)) unit
  (let* ((d (cat (around "(define-sort W () (_ BitVec " bits "))\n")
                 "(declare-const a W) (declare-const b W) (declare-const d W)
                  (declare-const x W) (declare-const take Bool)
                  (define-fun z () W (bvxor a a))
                  (define-fun one () W (bvneg (bvnot z)))
                  (define-fun delta () W (bvsub x a))
                  (define-fun arg () W (ite take b z))")))
    (lemma (cat "conditional/two points i" bits) d
      "(and (distinct d z) (= (bvand d (bvsub d one)) z))"
      "(= (= (bvand delta (bvnot d)) z) (or (= x a) (= x (bvadd a d))))")
    (lemma (cat "conditional/identity i" bits) d "true"
      "(and (= (bvadd x arg) (ite take (bvadd x b) x))
            (= (bvsub x arg) (ite take (bvsub x b) x))
            (= (bvor x arg) (ite take (bvor x b) x))
            (= (bvxor x arg) (ite take (bvxor x b) x)))")
    (lemma (cat "conditional/second step i" bits) d "true"
      "(= (bvadd (bvadd x a) b) (bvadd x (bvadd a b)))")))

(frame-laws)
(control-laws)
(partition-laws)
(series-laws)
(distance-laws)
(polynomial-laws)
(byte-map-laws)
(private-transfer-laws)
(mask-laws)
(vector-reduction-laws)
(conditional-laws "32")
(conditional-laws "64")
(reductions "bvadd" "(_ bv0 64)")
(reductions "bvmul" "(_ bv1 64)")
(reductions "bvand" "#xffffffffffffffff")
(reductions "bvor" "(_ bv0 64)")
(reductions "bvxor" "(_ bv0 64)")
(collector-laws)
(io-laws)


; Least-fixed-point induction, without an instruction-count bound.
; Source configuration is (pc, value, abstract world, issued bytes, status).
; The target additionally splits issued bytes into committed and buffered.
; Integers for world and event payloads are opaque names, not hashes.
; Primitives are coupled only when arguments and incoming worlds match.
; Fault and suspension have no successor. A mismatched pair reaches bad.
; The model does not assert that a concrete C execution always takes a step.
(defun transitions () str
 "(set-logic HORN)
  (declare-rel related (Int Int Int Int Int Int Int Int Int Int Int))
  (declare-rel bad ())
  (declare-rel exercised ())
  (declare-var pc Int) (declare-var tc Int)
  (declare-var x Int) (declare-var y Int)
  (declare-var h Int) (declare-var g Int)
  (declare-var n Int) (declare-var sent Int) (declare-var buf Int)
  (declare-var s Int) (declare-var t Int)
  (declare-var a Int) (declare-var b Int) (declare-var reply Int)
  (declare-var h1 Int) (declare-var status Int) (declare-var len Int)
  (declare-var i Int) (declare-var j Int) (declare-var base Int)
  (declare-var slots (Array Int Int))
  (rule (related pc x h 0 0 pc x h 0 0 0))
  (rule (=> (and (related pc x h n s tc y g sent buf t)
                 (or (distinct pc tc) (distinct x y) (distinct h g)
                     (distinct s t) (distinct n (+ sent buf)))) bad))
  ; Spill the result before branching to true/false continuations.
  (rule (=> (related pc x h n 0 tc y g sent buf 0)
     (related (ite (= x 0) b a) x h n 0
              (ite (distinct (select (store slots i y) i) 0) a b)
              (select (store slots i y) i) g sent buf 0)))
  ; Operating on a fresh slot cannot clobber any prior live register.
  (rule (=> (and (related pc x h n 0 tc y g sent buf 0) (< j base) (>= i base))
     (related (+ pc 1) x h n 0 (+ tc 1)
              (select (store (store slots j y) i a) j) g sent buf 0)))
  ; A transition of an arbitrary primitive, call or allocation.
  ; An equal request sees the same external choice. Error, suspension and
  ; normal return are all possible. Contradictory inputs are already bad.
  (rule (=> (and (related pc x h n 0 tc y g sent buf 0)
                 (= h g) (= x y) (<= 0 status) (<= status 2))
     (related a reply h1 n status a (select (store slots i reply) i) h1 sent buf status)))
  ; One output chunk, allowing a partial buffer drain.
  (rule (=> (and (related pc x h n 0 tc y g sent buf 0)
                 (>= len 0) (>= j 0) (<= j (+ buf len)))
     (related (+ pc 1) x h (+ n len) 0 (+ tc 1) y g (+ sent j) (- (+ buf len) j) 0)))
  ; A process launch or input request is an observation barrier.
  (rule (=> (and (related pc x h n 0 tc y g sent buf 0)
                 (distinct n (+ sent buf))) bad))
  (rule (=> (and (related pc x h n 0 tc y g sent buf 0) (>= len 0)
                 (= x y) (= h g) (<= 0 status) (<= status 2))
     (related a reply h1 (+ n len) status a reply h1 (+ sent buf len) 0 status)))
  (rule (=> (and (related pc x h n 0 tc y g sent buf 0) (> buf 0)) exercised))
  (query exercised)
  (query bad)")
(require-answer "unbounded/control, frame and stream simulation" (transitions) "sat\nunsat\n")


; Source adapter for the restricted one-expression C arithmetic ABI. The
; operator comes from the header, never from the expected source opcode.
(defun prefix? ((s str) (p str)) bool
  (and (>= (bytes s) (bytes p)) (= (slice s 0 (bytes p)) p)))
(defun strip ((s str) (prefix str) (suffix str)) str
  (let ((end (- (bytes s) (bytes suffix))))
    (if (and (prefix? s prefix) (>= end (bytes prefix)) (= (slice s end (bytes s)) suffix))
      (slice s (bytes prefix) end)
      (progn (error (cat "unsupported runtime syntax: " s)) ""))))
(defun lines-of ((s str)) node
  (let ((out (node "")))
    (fold (i 0 (bytes s)) (begin 0)
      (if (= (byte-at s i) 10)
        (progn (push! out (node (slice s begin i))) (+ i 1)) begin))
    out))
(defun lookup-line ((lines node) (prefix str)) str
  (let ((out (node "")))
    (fold (i 0 (size lines)) (n 0)
      (let ((s (tag (at lines i))))
        (if (prefix? s prefix)
          (progn (assert (= (tag out) "")) (set-tag! out s)) (assert true)) 0))
    (if (= (tag out) "") (progn (error (cat "missing ABI definition: " prefix)) "") (tag out))))
(defun binary-term ((op str)) str
  (cond ((= op "+") "(bvadd a b)") ((= op "-") "(bvsub a b)")
        ((= op "*") "(bvmul a b)") ((= op "&") "(bvand a b)")
        ((= op "|") "(bvor a b)") ((= op "^") "(bvxor a b)")
        ((= op "<") "(bvslt a b)") ((= op "<=") "(bvsle a b)")
        ((= op ">") "(bvsgt a b)") ((= op ">=") "(bvsge a b)")
        ((= op "==") "(= a b)")
        (else (error (cat "unknown C operator " op)) "")))
(defun decode-abi ((body str)) str
  (cond ((= body "(uint64_t)a.n << (b.n & 63)") "(bvshl a (bvand b (_ bv63 64)))")
        ((= body "a.n >> (b.n & 63)") "(bvashr a (bvand b (_ bv63 64)))")
        ((prefix? body "(uint64_t)")
         (let ((op (strip body "(uint64_t)a.n " " b.n")))
           (assert (or (= op "+") (= op "-") (= op "*"))) (binary-term op)))
        (else (let ((op (strip body "a.n " " b.n")))
                (assert (not (or (= op "+") (= op "-") (= op "*"))))
                (binary-term op)))))
(defun abi-proof ((lines node) (name str) (spec str)) unit
  (let* ((p (around "static V p_" name "(V a, V b) { return num("))
         (rhs (decode-abi (strip (lookup-line lines p) p "); }"))))
    (lemma (cat "runtime/" name)
      "(declare-const a (_ BitVec 64)) (declare-const b (_ BitVec 64))"
      "true" (around "(= " rhs (around " " spec ")")))))
(defun runtime-laws ((lines node)) unit
  (abi-proof lines "add" "((_ extract 63 0) (bvadd ((_ zero_extend 1) a) ((_ zero_extend 1) b)))")
  (abi-proof lines "sub" "(bvadd a (bvneg b))")
  (abi-proof lines "mul" "((_ extract 63 0) (bvmul ((_ zero_extend 64) a) ((_ zero_extend 64) b)))")
  (abi-proof lines "eq" "(not (distinct a b))")
  (abi-proof lines "lt" "(not (bvsge a b))")
  (abi-proof lines "le" "(not (bvsgt a b))")
  (abi-proof lines "ge" "(not (bvslt a b))")
  (abi-proof lines "gt" "(not (bvsle a b))")
  (abi-proof lines "band" "(bvnot (bvor (bvnot a) (bvnot b)))")
  (abi-proof lines "bor" "(bvnot (bvand (bvnot a) (bvnot b)))")
  (abi-proof lines "xor" "(bvor (bvand a (bvnot b)) (bvand (bvnot a) b))")
  (abi-proof lines "shl" "(bvshl a (bvurem b (_ bv64 64)))")
  (abi-proof lines "shr" "(bvashr a (bvurem b (_ bv64 64)))"))

; Reject drift in the traversal interfaces used by the graph and stream
; models. These checks pin assumptions, they do not model C pointer aliasing.
(defun require-next ((lines node) (first str) (next str)) unit
  (let ((count (fold (i 0 (- (size lines) 1)) (n 0)
                 (if (= (tag (at lines i)) first)
                   (progn (assert (= (tag (at lines (+ i 1))) next)) (+ n 1)) n))))
    (assert (> count 0))))
(defun interfaces ((lines node)) unit
  (require-next lines "    for (size_t i = 0; i < top; i++)" "        shade(roots[i]);")
  (require-next lines "        gray = o->gray;" "        shade(o->label);")
  (require-next lines "        for (size_t i = 0; i < o->len; i++)" "            shade(o->items[i]);")
  (require-next lines "    if (o && !o->marked) {" "        o->marked = true;")
  (require-next lines "        if (o->marked) {" "            o->marked = false;")
  (require-next lines "    entry(num(0), NULL);" "    publish_stdout();")
  (require-next lines "static V p_read(V path) {" "    publish_stdout();")
  (let ((forks (fold (i 1 (size lines)) (n 0)
                 (let ((s (tag (at lines i))))
                   (if (or (= s "    pid_t pid = fork();") (= s "        pid_t pid = fork();"))
                     (progn (assert (= (tag (at lines (- i 1)))
                             (if (prefix? s "        ") "        publish_stdout();" "    publish_stdout();")))
                            (+ n 1)) n)))))
    (assert (= forks 4)))
  (print "runtime interface checks passed"))

(let ((lines (lines-of (read-file (arg 0)))))
  (runtime-laws lines)
  (interfaces lines))

