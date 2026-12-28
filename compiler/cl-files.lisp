; Pathnames and compiled forms use image-local storage by default.
; Host mutations require an explicit trusted build root.
(defun cp-path ((path str)) node (one "path" (node path)))
(defun cp-text ((x node)) str
  (cond ((or (= (tag x) "path") (= (tag x) "text")) (get x 0))
        ((sf-file? x) (get x 2))
        (else "")))
(defun cp-after ((name str) (c i64)) i64
  (fold (i 0 (bytes name)) (k 0) (if (= (byte-at name i) c) (+ i 1) k)))
(defun cp-dir ((path str)) str (slice path 0 (cp-after path 47)))
(defun cp-file ((path str)) str (slice path (cp-after path 47) (bytes path)))
(defun cp-stem ((path str)) str
  (let ((i (cp-after path 46))) (if (<= i (cp-after path 47)) path (slice path 0 (- i 1)))))
(defun cp-merge ((path str) (base str)) str
  (if (= (peek path 0) 47) path (cat (cp-dir base) path)))
(defun cp-name ((s node) (x node)) str (cp-merge (cp-text (cp-physical s (cp-as-path s (cf-text-view s x) ""))) (cp-text (cf-text-view s (ci-var s "*default-pathname-defaults*")))))
(defun cp-present ((name str)) bool
  (/= (sb-file-date-raw name) ""))
; Explicit build-tree writes. The OS adapter receives literal argv and hex bytes,
; not evaluated Lisp or shell text. Root must be an existing, trusted directory.
(defun cp-host-root ((s node)) str (get s 49))
(defun cp-host-script () str
  "use strict; use warnings; use Cwd qw(abs_path); use File::Basename qw(dirname); use File::Temp qw(tempfile);
my ($op,$root,$a,$b)=@ARGV;
if ($op eq 'root') { my $r=abs_path($root); die 'invalid build root' unless defined($r) && -d $r && $r ne '/'; print $r; exit }
die 'build root changed' unless defined(abs_path($root)) && abs_path($root) eq $root && -d $root;
sub checked { my ($p,$mkdir)=@_; die 'outside build root' unless index($p,$root.'/')==0;
  my $cur=$root; my @parts=split m{/},substr($p,length($root)+1),-1;
  for my $i (0..$#parts) { my $part=$parts[$i]; die 'bad path component' if $part eq '';
    if ($part eq '.' || $part eq '..') {
      die 'not a file' if !$mkdir && $i==$#parts;
      if ($part eq '..') { die 'outside build root' if $cur eq $root; die 'not a directory' unless -d $cur; $cur=dirname($cur); }
      next;
    }
    $cur.='/'.$part; die 'symlink' if -l $cur;
    if ($mkdir || $i<$#parts) { if ($mkdir && !-e $cur) { mkdir($cur,0777) or die $!; } die 'not a directory' unless -d $cur; }
    elsif (-e $cur && !-f $cur) { die 'not a regular file'; }
  } return $cur;
}
if ($op eq 'mkdir') { $a =~ s{/$}{}; exit if $a eq $root; my $ex=-d $a; checked($a,1); print $ex?'0':'1'; exit; }
$a=checked($a,0);
if ($op eq 'check') { exit }
if ($op eq 'write') { local $/; my $hex=<STDIN>//''; die 'invalid bytes' if length($hex)%2 || $hex =~ /[^0-9a-f]/;
  my ($fh,$tmp)=tempfile('.lispect-output-XXXXXX',DIR=>dirname($a),UNLINK=>1);
  binmode($fh); print {$fh} pack('H*',$hex) or die $!; close($fh) or die $!;
  rename($tmp,$a) or die $!; exit; }
if ($op eq 'rename') { $b=checked($b,0); rename($a,$b) or die $!; exit }
if ($op eq 'delete') { unlink($a) or die $!; exit }
die 'unknown operation';")
(defun cp-host-run ((op str) (root str) (a str) (b str) (data str)) node
  (let ((cmd (add (add (add (add (two "/usr/bin/perl" (node "-e") (node (cp-host-script)))
                                  (node op)) (node root)) (node a)) (node b))))
    (run-process cmd data)))
(defun cp-host-io ((s node) (op str) (a str) (b str) (data str)) node
  (let ((r (cp-host-run op (cp-host-root s) a b data)))
    (unless (= (tag r) "0") (ci-error s "file-error" (cat3 op ": " a)) (progn0)) r))
(defun cp-host-config ((s node) (root str)) unit
  (let ((r (cp-host-run "root" root "" "" "")))
    (require (= (tag r) "0") "invalid --build-root")
    (require (= (cp-host-root s) "") "duplicate --build-root")
    (set-at! s 49 (node (get r 0)))))
(defun cp-host-write-date ((s node) (path str)) node
  (let ((value (sb-file-date-raw path)))
    (cond ((/= value "") (dl-add (node value) (iv-num (sp-epoch))))
          ; Image-local streams have no persistent timestamp yet.
          ((found (sf-object s path)) (ci-nil))
          (else (ci-io-error s "file-error" path (cp-path path))))))
(defun cp-directory-part ((s node) (part str)) node
  (cond ((= part "..") (ci-keyword s "up"))
        ((= part "*") (ci-keyword s "wild"))
        ((= part "**") (ci-keyword s "wild-inferiors"))
        (else (dl-text part))))
(defun cp-directory-list ((s node) (path str)) node
  (let ((dir (cp-dir path)) (parts (node "args")))
    (if (= dir "") (ci-nil)
      (let* ((absolute (= (peek dir 0) 47)) (start (iv-num (if absolute 1 0))))
        (push! parts (ci-keyword s (if absolute "absolute" "relative")))
        (fold (i (pos start) (bytes dir)) (dummy 0)
          (when (= (byte-at dir i) 47)
            (when (> i (pos start)) (push! parts (cp-directory-part s (slice dir (pos start) i))))
            (move start (+ i 1))) 0)
        (dl-suffix parts 0)))))
 ; Unix mapping of relative :UP components. Preserve .. in namestrings
; as src/code/target-pathname.lisp MERGE-DIRECTORIES does for :UP.
(defun cp-directory-component ((s node) (value node)) str
  (cond ((or (= (ci-kw value) "up") (= (ci-kw value) "back")) "..")
        ((= (ci-kw value) "wild") "*")
        ((= (ci-kw value) "wild-inferiors") "**")
        (else (cp-text (cf-text-view s value)))))
 ; SBCL src/code/target-pathname.lisp. Keep the Unix namestring in
; slot 0 for the file adapter. MAKE-PATHNAME can also represent components
; that have no Unix spelling (version, explicit NIL, empty relative dir).
(defun cp-designator? ((x node)) bool
  (or (= (tag x) "path") (= (tag x) "text") (sf-file? x)))
(defun cp-component ((s node) (text str)) node
  (if (= text "*") (ci-keyword s "wild") (dl-text text)))
 ; SBCL src/code/target-pathname.lisp, logical hosts and namestrings.
; Index canonical rules separately from the user's original translation list.
(defun cp-logical? ((x node)) bool (and (= (tag x) "path") (= (size x) 6)))
(defun cp-host-key ((host str)) str (cat "logical-host:" (dialect-upper host)))
(defun cp-host-entry ((s node) (host str)) node (ci-get (at s 21) (cp-host-key host)))
(defun cp-logical-word? ((word str) (pattern bool)) bool
  (and (> (bytes word) 0)
    (fold (i 0 (bytes word)) (ok true)
      (let ((c (byte-at word i)))
        (and ok (or (and (>= c 65) (<= c 90)) (and (>= c 48) (<= c 57))
                    (= c 45) (and pattern (= c 42))))))))
(defun cp-logical-error ((s node) (value node)) node
  (let ((ty (ci-intern (ci-package s "lispect-xc-print") "logical-namestring")))
    (ci-exit s "error" (node "type-error")
      (add (add (two "condition" (node "type-error") (node "logical-pathname")) value) ty))))
(defun cp-tokenize ((text str) (separator i64)) node
  (let ((out (node "parts")) (start (iv-num 0)))
    (fold (i 0 (bytes text)) (k 0)
      (when (= (byte-at text i) separator)
        (put out (slice text (pos start) i)) (move start (+ i 1))) 0)
    (put out (slice text (pos start) (bytes text))) out))
(defun cp-logical-piece ((s node) (word str) (original node)) node
  (if (and (cp-logical-word? word true) (not (repl-contains word "**")))
    (cp-component s word) (cp-logical-error s original)))
(defun cp-logical-version ((s node) (word str) (original node)) node
  (cond ((= word "*") (ci-keyword s "wild"))
        ((= word "NEWEST") (ci-keyword s "newest"))
        ((and (dialect-digits? word) (>= (peek word 0) 48) (/= (tag (cr-int word)) "0")) (cr-int word))
        (else (cp-logical-error s original))))
(defun cp-logical-parse ((s node) (host str) (body str) (original node)) node
  (let* ((relative (= (peek body 0) 59))
         (dirs (cp-tokenize (if relative (slice body 1 (bytes body)) body) 59))
         (end (- (size dirs) 1)) (file (get dirs end)) (chunks (cp-tokenize file 46))
         (parts (one "args" (ci-keyword s (if relative "relative" "absolute")))))
    (fold (i 0 end) (k 0)
      (let ((word (get dirs i)))
        (push! parts (if (or (= word "**") (= word "..")) (cp-directory-part s word)
                       (cp-logical-piece s word original)))) 0)
    (let ((p (two "path" (node (cat3 host ":" body)) (dl-suffix parts 0))))
      (push! p (if (= file "") (ci-nil) (cp-logical-piece s (get chunks 0) original)))
      (push! p (if (> (size chunks) 1) (cp-logical-piece s (get chunks 1) original) (ci-nil)))
      (push! p (if (> (size chunks) 2) (cp-logical-version s (get chunks 2) original) (ci-nil)))
      (push! p (dl-text host))
      (if (or (> (size chunks) 3) (not (ci-ok s))) (cp-logical-error s original) p))))
(defun cp-as-path ((s node) (x node) (default-host str)) node
  (cond ((and (= (tag x) "path") (> (size x) 1)) x)
        ((and (sf-file? x) (> (size (at x 2)) 0)) (at (at x 2) 0))
        (else
         (let* ((text (cp-text x)) (colon (cp-after text 58))
                (host (if (> colon 0) (dialect-upper (slice text 0 (- colon 1))) default-host)))
           (cond ((and (/= host "") (found (cp-host-entry s host)))
                  (cp-logical-parse s host (dialect-upper (slice text colon (bytes text))) x))
                 ((/= default-host "") (cp-logical-error s x))
                 ((= (tag x) "path") x)
                 (else (cp-path text)))))))
(defun cp-set-translations ((s node) (hosts node) (value node)) node
  (let* ((h (cf-text-view s (ci-arg hosts 0))) (name (dialect-upper (cp-text h)))
         (key (cp-host-key name)) (old (cp-host-entry s name)) (rules (node "rules")))
    (cond ((/= (size hosts) 1) (ci-bad s "logical-pathname-translations"))
          ((/= (tag h) "text") (ci-wrong s "logical-pathname-translations" h "string"))
          ((not (cp-logical-word? name false)) (ci-type-error s "invalid logical host"))
          (else
           (ci-put (at s 21) key (two "host" value rules))
           (each (ci-pack s value) (lambda ((rule node)) unit
             (when (ci-ok s)
               (let* ((pair (ci-pack s rule)) (from (cf-text-view s (ci-arg pair 0)))
                      (to (cf-text-view s (ci-arg pair 1))))
                 (cond ((/= (size pair) 2) (ci-bad s "logical pathname translation") (progn0))
                       ((not (cp-designator? to)) (cp-designator-error s "translation" to) (progn0))
                       ((not (cp-designator? from)) (cp-logical-error s from) (progn0))
                       (else
                        (let ((p (cp-as-path s from name)))
                          (if (cp-logical? p)
                            (push! rules (two "rule" p (cp-fields s to)))
                            (progn (cp-logical-error s from) (progn0))))))))))
           (if (ci-ok s) value (progn (ci-put (at s 21) key old) (ci-nil)))))))
(defun cp-logical-dir ((s node) (dir node)) str
  (let ((out (node "text-parts")))
    (when (= (ci-kw (ci-car dir)) "relative") (put out ";"))
    (each (ci-pack s (ci-cdr dir)) (lambda ((x node)) unit
      (put out (cp-directory-component s x)) (put out ";")))
    (join out "")))
(defun cp-logical-file ((s node) (name node) (typ node) (version node)) str
  (cat3 (cp-directory-component s name)
        (if (ci-null typ) "" (cat "." (cp-directory-component s typ)))
        (cond ((ci-null version) "") ((= (ci-kw version) "wild") ".*")
              ((= (ci-kw version) "newest") ".NEWEST") (else (cat "." (tag version))))))
(defun cp-assemble ((s node) (host str) (dir node) (name node) (typ node) (version node)) node
  (if (/= host "")
    (let ((body (dialect-upper (cat (cp-logical-dir s dir) (cp-logical-file s name typ version)))))
      (if (found (cp-host-entry s host)) (cp-logical-parse s host body (dl-text body))
        (ci-error s "type-error" "unknown logical host")))
    (let* ((path (cat3 (cp-prefix s dir) (cp-directory-component s name)
                       (if (or (ci-null typ) (= (ci-kw typ) "unspecific")) ""
                         (cat "." (cp-directory-component s typ)))))
           (parts (two "path" (node path) dir)))
      (push! parts name) (push! parts typ) (push! parts version) parts)))
(defun cp-host-name ((p node)) str (if (cp-logical? p) (cp-text (at p 5)) ""))
; Record a span for every matched pattern position. Backtracking replaces
; the span for that wildcard and all subsequent pieces on the next pass.
(defun cp-span ((spans node) (j i64) (start i64) (end i64)) unit
  (when (found spans) (set-at! spans j (two "span" (iv-num start) (iv-num end)))))
(defun cp-captures ((s node) (xs node) (ys node) (directory bool)) node
  (let ((spans (node "spans")) (subs (node "args")))
    (each ys (lambda ((y node)) unit (push! spans (missing))))
    (if (cp-match-spans? s xs ys directory spans)
      (fold (j 0 (size ys)) (v subs)
        (let* ((piece (at ys j)) (span (at spans j)) (start (pos (at span 0))) (end (pos (at span 1))))
          (cond ((and directory (cp-many? piece))
                 (let ((parts (node "args")))
                   (fold (k start end) (n 0) (push! parts (at xs k)) 0)
                   (push! v (dl-suffix parts 0))))
                ((and directory (= (ci-kw piece) "wild")) (push! v (at xs start)))
                ((and directory (cp-wild-field? s piece))
                 (each (cp-captures s (cp-pieces (cp-text (at xs start)) false)
                                      (cp-pieces (cp-text piece) true) false)
                       (lambda ((part node)) unit (push! v part))))
                ((and (not directory) (/= (tag piece) "text"))
                 (let ((out (node "chars")))
                   (fold (k start end) (n 0) (put out (get (at xs k) 0)) 0)
                   (push! v (dl-text (join out "")))))
                (else (progn0))) v))
      (progn (ci-error s "error" "pathname pattern does not match") subs))))
(defun cp-substitution ((s node) (subs node) (cursor node) (flip bool)) node
  (let ((i (pos cursor)))
    (move cursor (+ 1 i))
    (if (< i (size subs)) (cp-case-field s (at subs i) flip)
      (ci-error s "error" "too few wildcard substitutions"))))
(defun cp-interpolate ((s node) (to node) (subs node) (cursor node) (flip bool)) node
  (let ((out (node "strings")))
    (each (cp-pieces (cp-text to) true) (lambda ((part node)) unit
      (put out (if (= (tag part) "text") (get part 0)
                 (cp-text (cp-substitution s subs cursor flip))))))
    (dl-text (join out ""))))
(defun cp-translate-field ((s node) (source node) (from node) (to node) (flip bool)) node
  (cond ((or (ci-null to) (= (ci-kw to) "wild")) (cp-case-field s source flip))
        ((not (cp-wild-field? s to)) to)
        ((= (ci-kw from) "wild") (cp-interpolate s to (one "args" source) (iv-num 0) flip))
        ((and (= (tag source) "text") (cp-wild-field? s from))
         (cp-interpolate s to (cp-captures s (cp-pieces (cp-text source) false)
                                (cp-pieces (cp-text from) true) false) (iv-num 0) flip))
        (else (cp-case-field s source flip))))
(defun cp-translate-dir ((s node) (source node) (from node) (to node) (flip bool)) node
  (cond ((ci-null to) (cp-case-field s source flip))
        ((not (cp-wild-field? s to)) to)
        (else
         (let* ((parts (ci-pack s source)) (template (ci-pack s from))
                (subs (if (ci-null source) (one "args" (ci-nil))
                        (cp-captures s parts template true)))
                (cursor (iv-num 0)) (out (node "args")))
           (each (ci-pack s to) (lambda ((piece node)) unit
             (cond ((cp-many? piece)
                    (each (ci-pack s (cp-substitution s subs cursor flip))
                      (lambda ((x node)) unit (push! out x))))
                   ((= (ci-kw piece) "wild") (push! out (cp-substitution s subs cursor flip)))
                   ((cp-wild-field? s piece) (push! out (cp-interpolate s piece subs cursor flip)))
                   (else (push! out piece)))))
           (dl-suffix out 0)))))
(defun cp-translate ((s node) (source node) (from node) (to node)) node
  (let ((flip (not (= (cp-logical? source) (cp-logical? to)))))
    (if (not (cp-path-match? s source from)) (ci-error s "error" "source does not match translation")
      (cp-assemble s (cp-host-name to)
        (cp-translate-dir s (at source 1) (at from 1) (at to 1) flip)
        (cp-translate-field s (at source 2) (at from 2) (at to 2) flip)
        (cp-translate-field s (at source 3) (at from 3) (at to 3) flip)
        (cp-translate-field s (at source 4) (at from 4) (at to 4) false)))))
(defun cp-physical ((s node) (path node)) node
  (if (not (cp-logical? path)) path
    (let ((seen (ci-table 7)) (current (dl-box path)))
      (while (and (ci-ok s) (cp-logical? (at current 0)) (ci-budget s))
        (let* ((p (at current 0)) (rules (at (cp-host-entry s (cp-host-name p)) 1))
               (rule (fold (j 0 (size rules)) (match (missing))
                       (if (or (found match) (not (cp-path-match? s p (at (at rules j) 0)))) match (at rules j)))))
          (cond ((not (found rule)) (ci-io-error s "file-error" "no logical translation" p))
                ((found (ci-get seen (cp-text p))) (ci-io-error s "file-error" "circular logical translation" p))
                (else (ci-put seen (cp-text p) p) (dl-store current (cp-translate s p (at rule 0) (at rule 1)))))
          (progn0)))
      (if (ci-ok s) (at current 0) (ci-nil)))))
(defun cp-load-translations ((s node) (host node)) node
  (let* ((name (dialect-upper (cp-text host)))
         (site (cat3 "SYS:SITE;" name ".TRANSLATIONS.NEWEST")))
    (cond ((not (cp-logical-word? name false)) (ci-type-error s "invalid logical host"))
          ((not (found (cp-host-entry s "SYS"))) (ci-io-error s "file-error" "no SYS host" (cp-path site)))
          (else
           (let ((stream (sf-open s (one "args" (dl-text site)))))
             (if (not (ci-ok s)) (ci-nil)
               (let ((rules (ct-io s "read" (one "args" stream) stream (ci-nil))))
                 (sf-close s stream false)
                 (when (ci-ok s) (cp-set-translations s (one "args" host) rules) (progn0))
                 (dl-bool (ci-ok s)))))))))
(defun cp-logical-operation ((s node) (op str) (args node) (x node)) node
  (let* ((n (size args)) (translate (= op "translate-pathname"))
         (minimum (if translate 3 1)))
    (cond ((< n minimum) (ci-bad s op))
          ((or (= op "logical-pathname-translations") (= op "load-logical-pathname-translations"))
           (cond ((/= n 1) (ci-bad s op))
                 ((/= (tag x) "text") (ci-wrong s op x "string"))
                 (else
                  (let ((h (cp-host-entry s (cp-text x))))
                    (if (= op "logical-pathname-translations")
                      (if (found h) (at h 0) (ci-type-error s "unknown logical host"))
                      (if (found h) (ci-nil) (cp-load-translations s x)))))))
          ((= op "logical-pathname")
           (cond ((/= n 1) (ci-bad s op))
                 ((cp-logical? x) x)
                 ((not (or (= (tag x) "text") (sf-file? x))) (cp-logical-error s x))
                 (else (let ((p (cp-as-path s x ""))) (if (cp-logical? p) p (cp-logical-error s x))))))
          ((not (cp-designator? x)) (cp-designator-error s op x))
          (else
           (when (> n minimum) (ce-validate-key-tail s (node "keys") false args minimum))
           (cond ((not (ci-ok s)) (ci-nil))
                 (translate
                  (let ((from (cf-text-view s (at args 1))) (to (cf-text-view s (at args 2))))
                    (cond ((not (cp-designator? from)) (cp-designator-error s op from))
                          ((not (cp-designator? to)) (cp-designator-error s op to))
                          (else (cp-translate s (cp-fields s x) (cp-fields s from) (cp-fields s to))))))
                 (else (cp-physical s (cp-as-path s x ""))))))))
(defun cp-parse-namestring ((s node) (args node)) node
  (let* ((x (cf-text-view s (ci-arg args 0))) (host (cf-text-view s (ci-arg args 1)))
         (defaults (if (> (size args) 2) (ci-arg args 2) (ci-var s "*default-pathname-defaults*")))
         (start (ci-opt args 3 "start" (iv-num 0))) (end (ci-opt args 3 "end" (ci-nil))))
    (when (> (size args) 3)
      (ce-validate-key-tail s (add (two "keys" (ci-keyword s "start") (ci-keyword s "end"))
                                   (ci-keyword s "junk-allowed")) false args 3))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= (size args) 0) (ci-bad s "parse-namestring"))
          ((not (cp-designator? x)) (cp-designator-error s "parse-namestring" x))
          ((not (or (ci-null host) (= (tag host) "text"))) (ci-type-error s "pathname host"))
          ((/= (tag x) "text") (two "values" (cp-as-path s x "") start))
          (else
           (let* ((len (dl-length x)) (stop (if (ci-null end) len end)))
             (if (not (ca-replace-bounds? start stop (pos len))) (ci-type-error s "namestring bounds")
               (let* ((part (dl-subseq x start stop))
                      (name (if (ci-null host) (cp-host-name defaults) (dialect-upper (cp-text host))))
                      (p (cp-as-path s part name)))
                 (cond ((not (ci-ok s)) (ci-nil))
                       ((and (not (ci-null host)) (/= (cp-host-name p) name))
                        (ci-error s "parse-error" "pathname host mismatch"))
                       (else (two "values" p stop))))))))))
 ; SBCL target-pathname.lisp PRINT-OBJECT and Unix namestrings.
; A missing name with a type would read back as a dotfile.
(defun cp-type-without-name? ((p node)) bool
  (and (= (size p) 5) (ci-null (at p 2)) (not (ci-null (at p 3)))
       (/= (ci-kw (at p 3)) "unspecific")))
(defun cp-print-path ((s node) (p node) (escape bool)) str
  (let ((readable (dl-truth (ci-var s "*print-readably*"))))
    (cond ((and readable (or (cp-type-without-name? p)
                  (and (= (size p) 5) (not (ci-null (at p 4)))
                       (or (/= (ci-kw (at p 4)) "newest") (ci-null (at p 2))))))
           (ci-exit s "error" (node "print-not-readable")
             (add (two "condition" (node "print-not-readable") (node "no readable namestring")) p)) "")
          ((cp-type-without-name? p) "#<PATHNAME (with no namestring)>")
          ((or escape readable) (cat "#P" (dl-quoted (get p 0))))
          (else (get p 0)))))
(defun cp-namestring ((s node) (op str) (x node)) node
  (let* ((p (cp-as-path s x "")) (path (cp-text p)))
    (if (and (ci-has " namestring file-namestring " op) (cp-type-without-name? p))
      (ci-error s "file-error" "pathname type without a name")
      (dl-text (cond ((= op "host-namestring") (cp-host-name p))
                   ((= op "namestring") path)
                   ((= op "directory-namestring")
                    (if (cp-logical? p) (cp-logical-dir s (at p 1)) (cp-dir path)))
                   ((cp-logical? p) (cp-logical-file s (at p 2) (at p 3) (at p 4)))
                   (else (cp-file path)))))))
(defun cp-merge-fields ((s node) (x node) (args node)) node
  (let* ((base (cf-text-view s (if (> (size args) 1) (at args 1) (ci-var s "*default-pathname-defaults*"))))
         (p (cp-fields s x)) (d (cp-fields s base))
         (name (if (ci-null (at p 2)) (at d 2) (at p 2)))
         (typ (if (ci-null (at p 3)) (at d 3) (at p 3)))
         (ver (cond ((not (ci-null (at p 4))) (at p 4))
                    ((and (ci-null (at p 2)) (not (ci-null (at d 4)))) (at d 4))
                    ((> (size args) 2) (at args 2)) (else (ci-keyword s "newest"))))
         (dir (cond ((ci-null (at p 1)) (at d 1))
                    ((and (= (ci-kw (ci-car (at p 1))) "relative") (ci-pair (at d 1)))
                     (dl-concat-lists (two "args" (at d 1) (ci-cdr (at p 1)))))
                    (else (at p 1)))))
    (cp-assemble s (cp-host-name p) dir name typ ver)))
(defun cp-fields ((s node) (value node)) node
  (let ((x (cp-as-path s value ""))) (cp-parsed-fields s x)))
(defun cp-parsed-fields ((s node) (x node)) node
  (if (and (= (tag x) "path") (> (size x) 1)) x
    (let* ((path (cp-text x)) (file (cp-file path)) (dot (cp-after file 46))
           (name (if (> dot 1) (slice file 0 (- dot 1)) file))
           (typ (if (> dot 1) (cp-component s (slice file dot (bytes file))) (ci-nil)))
           (parts (two "path" (node path) (cp-directory-list s path))))
      (push! parts (if (= name "") (ci-nil) (cp-component s name)))
      (push! parts typ)
      (push! parts (if (= file "") (ci-nil) (ci-keyword s "newest")))
      parts)))
(defun cp-common-case ((x node)) node
  (if (/= (tag x) "text") x
    (let* ((text (get x 0)) (up (dialect-upper text)) (down (lower text)))
      (dl-text (cond ((= text up) down) ((= text down) up) (else text))))))
(defun cp-case-field ((s node) (x node) (common bool)) node
  (cond ((not common) x)
        ((ci-pair x)
         (let ((parts (node "args")))
           (each (ci-pack s x) (lambda ((part node)) unit (push! parts (cp-common-case part))))
           (dl-suffix parts 0)))
        (else (cp-common-case x))))
(defun cp-directory-value ((s node) (dir node)) node
  (cond ((= (ci-kw dir) "wild") (cp-directory-list s "/**/"))
        ((cf-string-object? dir)
         (dl-pair (ci-keyword s "absolute") (dl-pair (cf-text-view s dir) (ci-nil))))
        (else dir)))
(defun cp-prefix ((s node) (dir node)) str
  (if (not (ci-pair dir)) ""
    (let ((parts (ci-pack s (ci-cdr dir))))
      (fold (i 0 (size parts)) (v (if (= (ci-kw (ci-car dir)) "absolute") "/" ""))
        (cat3 v (cp-directory-component s (at parts i)) "/")))))
(defun cp-make ((s node) (args node)) node
  (let* ((defaults (cp-fields s (cf-text-view s (ci-opt args 0 "defaults" (ci-nil)))))
         (common (= (ci-kw (ci-opt args 0 "case" (ci-nil))) "common"))
         (d (ci-opt args 0 "directory" (missing)))
         (n (ci-opt args 0 "name" (missing))) (ty (ci-opt args 0 "type" (missing)))
         (dir (if (found d) (cp-case-field s (cp-directory-value s d) common) (at defaults 1)))
         (name (if (found n) (cp-case-field s (cf-text-view s n) common) (at defaults 2)))
         (typ (if (found ty) (cp-case-field s (cf-text-view s ty) common) (at defaults 3)))
         (host (ci-opt args 0 "host" (if (cp-logical? defaults) (at defaults 5) (ci-nil)))))
    (cp-assemble s (dialect-upper (cp-text (cf-text-view s host))) dir name typ
                 (ci-opt args 0 "version" (at defaults 4)))))
(defun cp-wild-field? ((s node) (field node)) bool
  (cond ((ci-pair field)
         (let ((parts (ci-pack s field)))
           (fold (i 0 (size parts)) (hit false) (or hit (cp-wild-field? s (at parts i))))))
        ((= (tag field) "text")
         (let ((v (get field 0))) (or (repl-contains v "*") (repl-contains v "?") (repl-contains v "["))))
        (else (ci-has " wild wild-inferiors " (ci-kw field)))))
(defun cp-wild ((s node) (parts node) (key node)) node
  (let ((k (ci-kw key)))
    (cond ((and (not (ci-null key)) (not (ci-has " host device directory name type version " k)))
           (ci-type-error s "wild-pathname-p"))
          (else (dl-bool (or (and (or (= k "") (= k "directory")) (cp-wild-field? s (at parts 1)))
                             (and (or (= k "") (= k "name")) (cp-wild-field? s (at parts 2)))
                             (and (or (= k "") (= k "type")) (cp-wild-field? s (at parts 3)))
                             (and (or (= k "") (= k "version")) (cp-wild-field? s (at parts 4)))))))))
 ; PATTERN-MATCHES and DIRECTORY-COMPONENTS-MATCH share the same
; zero-or-more transition. Retain only the last wildcard and its next
; input position, so deeply nested directories need no host recursion.
(defun cp-pieces ((text str) (pattern bool)) node
  (let ((pieces (node "pieces")) (p (iv-num 0)))
    (while (< (pos p) (bytes text))
      (let ((ch (cr-char-at text (pos p))))
        (ct-skip-character text p)
        (cond ((and pattern (= ch "*")) (push! pieces (node "many")))
              ((and pattern (= ch "?")) (push! pieces (node "single")))
              ((and pattern (= ch "["))
               (let ((start (pos p)))
                 (while (and (< (pos p) (bytes text)) (/= (peek text (pos p)) 93))
                   (ct-skip-character text p))
                 (if (< (pos p) (bytes text))
                   (progn (push! pieces (one "charset" (node (slice text start (pos p)))))
                          (ct-skip-character text p))
                   (progn (push! pieces (dl-text ch)) (move p start)))))
              (else (push! pieces (dl-text ch))))))
    pieces))
(defun cp-piece-match? ((s node) (x node) (y node) (directory bool)) bool
  (cond (directory (cp-component-match? s x y))
        ((= (tag y) "single") true)
        ((= (tag y) "charset") (repl-contains (get y 0) (get x 0)))
        (else (= (get x 0) (get y 0)))))
(defun cp-many? ((x node)) bool
  (or (= (tag x) "many") (= (ci-kw x) "wild-inferiors")))
(defun cp-match-pieces? ((s node) (xs node) (ys node) (directory bool)) bool
  (cp-match-spans? s xs ys directory (missing)))
(defun cp-match-spans? ((s node) (xs node) (ys node) (directory bool) (spans node)) bool
  (let ((i (iv-num 0)) (j (iv-num 0)) (resume (iv-num 0)) (retry (iv-num 0)))
    (while (< (pos i) (size xs))
      (cond ((and (< (pos j) (size ys)) (cp-many? (at ys (pos j))))
             (cp-span spans (pos j) (pos i) (pos i))
             (move j (+ 1 (pos j))) (move resume (pos j)) (move retry (pos i)))
            ((and (< (pos j) (size ys)) (cp-piece-match? s (at xs (pos i)) (at ys (pos j)) directory))
             (cp-span spans (pos j) (pos i) (+ 1 (pos i)))
             (move i (+ 1 (pos i))) (move j (+ 1 (pos j))))
            ((> (pos resume) 0)
             (move retry (+ 1 (pos retry))) (move i (pos retry)) (move j (pos resume))
             (when (found spans) (set-at! (at spans (- (pos j) 1)) 1 (iv-num (pos i)))))
            (else (move i (+ 1 (size xs))))))
    (while (and (< (pos j) (size ys)) (cp-many? (at ys (pos j)))) (cp-span spans (pos j) (pos i) (pos i)) (move j (+ 1 (pos j))))
    (and (= (pos i) (size xs)) (= (pos j) (size ys)))))
(defun cp-component-match? ((s node) (x node) (y node)) bool
  (or (ci-eql x y) (= (ci-kw y) "wild")
      (and (= (tag x) "text") (= (tag y) "text")
           (or (= (get x 0) (get y 0))
               (and (cp-wild-field? s y)
                    (cp-match-pieces? s (cp-pieces (get x 0) false) (cp-pieces (get y 0) true) false))))))
(defun cp-path-match? ((s node) (x node) (y node)) bool
  (let ((dir (at x 1)) (wild (at y 1)))
    (and (= (cp-host-name x) (cp-host-name y))
         (or (not (cp-logical? y)) (ci-null (at y 4)) (cp-component-match? s (at x 4) (at y 4)))
         (or (ci-null wild)
             (and (ci-null dir) (= (ci-kw (ci-car (ci-cdr wild))) "wild-inferiors"))
             (cp-match-pieces? s (ci-pack s dir) (ci-pack s wild) true))
         (or (ci-null (at y 2)) (cp-component-match? s (at x 2) (at y 2)))
         (or (ci-null (at y 3)) (cp-component-match? s (at x 3) (at y 3))))))
(defun cp-designator-error ((s node) (op str) (value node)) node
  (let ((ty (dl-pair (ci-cl-symbol s "or")
              (dl-pair (ci-cl-symbol s "pathname")
                (dl-pair (ci-cl-symbol s "string")
                  (ci-two (ci-cl-symbol s "file-stream") (ci-cl-symbol s "synonym-stream")))))))
    (ci-exit s "error" (node "type-error")
      (add (add (two "condition" (node "type-error") (node op)) value) ty))))
(defun cp-inspect ((s node) (op str) (args node) (x node)) node
  (let* ((n (size args)) (y (if (> n 1) (cf-text-view s (at args 1)) (ci-nil)))
         (match (= op "pathname-match-p")) (wild (= op "wild-pathname-p")) (version (= op "pathname-version")))
    (cond ((or (= n 0) (and match (/= n 2)) (and wild (> n 2)) (and version (/= n 1))) (ci-bad s op))
          ((not (cp-designator? x)) (cp-designator-error s op x))
          ((and match (not (cp-designator? y))) (cp-designator-error s op y))
          (match (dl-bool (cp-path-match? s (cp-fields s x) (cp-fields s y))))
          (wild (cp-wild s (cp-fields s x) y))
          (version (at (cp-fields s x) 4))
          (else
           (when (> n 1) (ce-validate-key-tail s (one "keys" (ci-keyword s "case")) false args 1))
           (let ((how (ci-kw (ci-opt args 1 "case" (ci-keyword s "local")))))
             (cond ((not (ci-ok s)) (ci-nil))
                   ((not (ci-has " common local " how)) (ci-type-error s op))
                   ((or (= op "pathname-host") (= op "pathname-device"))
                    (let ((p (cp-fields s x)))
                      (if (cp-logical? p)
                        (if (= op "pathname-host") (at p 5) (ci-keyword s "unspecific")) (ci-nil))))
                   (else (cp-case-field s (at (cp-fields s x)
                           (cond ((= op "pathname-directory") 1) ((= op "pathname-name") 2) (else 3)))
                           (and (= how "common") (not (cp-logical? (cp-as-path s x ""))))))))))))
(defun cp-diagnose ((s node) (name str) (position i64)) unit
  (let* ((transfer (at s 5)) (v (at transfer 1)))
    (console "stderr" (cat4 name "@" (decimal position)
      (cat4 " " (tag transfer) " " (cat (ci-show v false 0) "\n"))))
    (move (at s 10) (+ 1 (pos (at s 10))))
    (set-at! s 5 (missing))))
 ; SBCL src/code/target-load.lisp: honor LOAD's print controls per
; call and read stream forms one at a time so changes affect the next read.
(defun cp-report-form ((s node) (v node)) unit
  (let ((enabled (ci-var s "%file-print")))
    (when (and (found enabled) (dl-truth enabled) (ci-ok s))
      (ct-emit s (ci-var s "*standard-output*") (cat (ci-print-value s (dl-primary v) true 0) "\n")))))
(defun cp-stream-load ((s node) (stream node)) node
  (let* ((end (node "load-eof")) (args (add (two "args" stream (ci-nil)) end))
         (done (missing)) (saved (get s 8)))
    (set-at! s 4 (ci-env (ci-env (at s 4) "*load-pathname*" (if (sf-file? stream) (cp-as-path s stream "") (ci-nil)))
                         "*load-truename*" (if (sf-file? stream) (cp-as-path s stream "") (ci-nil))))
    (while (and (ci-ok s) (not (found done)))
      (let ((v (ct-io s "read" args stream (ci-nil))))
        (if (same-node? v end) (set-tag! done "yes")
          (when (ci-ok s) (cp-report-form s (sx-load s v))))))
    (set-tag! (at s 8) saved)
    (if (ci-ok s) (ci-yes) (ci-nil))))
(defun cp-forms ((s node) (name str) (src str) (compile bool) (cache node)) node
  (let ((p (iv-num 0)) (code (node "code")) (v (dl-box (ci-nil))) (saved (get s 8)))
    (when (not (found cache)) (cr-space s src p))
    (while (and (ci-ok s) (if (found cache) (< (pos p) (size cache)) (< (pos p) (bytes src))))
      (let ((i (pos p)))
        ; Adapter-only retries may retain the decoded graph or source
        ; buffer. The ordinary file checkpoint always rereads disk.
        (when (and (not compile) (> (size (at s 53)) 3)
                   (= (pos (at s 16)) (+ 1 (pos (at (at s 53) 1))))
                   (>= (pos (at (at s 53) 1)) 0))
          (cp-advance s (at s 53) (cat3 name (if (found cache) " component " " at byte ") (decimal i))
                      (get (at s 53) 2)))
        (set-tag! (at s 8) (get s 34))
        (set-at! s 7 (ci-table 7))
        (let ((form (if (found cache) (progn (move p (+ 1 i)) (at cache i)) (cr-read s src p 0 false))))
          (when (and (ci-ok s) (found form))
            (if compile
              (progn (sn-process-file s code form false 0) (cp-report-form s form))
              (progn (dl-store v (sx-load s form)) (cp-report-form s (at v 0)))))
          (when (and (not (ci-ok s)) (= (tag s) "trace") (= (get s 5) "error"))
            (console "stderr" (cat4 (if (found cache) "component " "byte ") (decimal i) " in " (cat name "\n"))))
          (when (and (not (ci-ok s)) (= (get s 15) "1") (= (get s 5) "error"))
            (cp-diagnose s name i)))
        (unless (found cache) (cr-space s src p))))
    (set-tag! (at s 8) saved) (if compile code (at v 0))))
(defun cp-compiled-path? ((path str)) bool
  (let ((i (cp-after path 46)))
    (and (> i (cp-after path 47))
         (ci-has " lpc fasl lpc-tmp fasl-tmp lpc-scratch fasl-scratch " (lower (slice path i (bytes path)))))))
(defun cp-compile-path ((s node) (args node) (x node)) node
  (let* ((source (cp-name s x)) (requested (ci-opt args 1 "output-file" (ci-nil))))
    (if (ci-null requested) (cp-path (cat (cp-stem source) ".lpc"))
      (let* ((name (cp-text requested))
             (full (if (= (cp-after name 47) 0) (cp-merge name source) (cp-name s requested))))
        (if (= name "") (ci-type-error s "compile-file output pathname")
          (cp-path (if (> (cp-after full 46) (cp-after full 47)) full (cat full ".lpc"))))))))
(defun cp-read-compiled ((s node) (path str)) node
  (if (= (cp-host-root s) "") (ci-error s "file-error" "persistent FASL requires trusted --build-root")
    (progn
      (when (= (tag s) "trace") (console "stderr" (cat3 "FASL " path "\n")))
      (cp-host-io s "check" path "" "")
      (if (ci-ok s)
        (let ((octets (sf-octets s path (ci-two (cr-atom s "unsigned-byte") (iv-num 8)))))
          (cond ((not (ci-ok s)) (ci-nil))
                ((fl-header? octets) (ab-thaw s octets))
                (else (fo-file-thaw s octets)))) (ci-nil)))))
(defun cp-cache-for-load ((s node) (path str) (compile bool)) node
  (let ((cached (ci-get (at s 13) path)))
    (cond ((and (not compile) (= (size cached) 1) (= (get cached 0) "frozen-file"))
           (fo-file-thaw s (at (at cached 0) 0)))
          ((and (not compile) (not (found cached)) (cp-compiled-path? path) (cp-present path))
           (cp-read-compiled s path))
          (else cached))))
(defun cp-save-compiled ((s node) (source str) (dest str) (code node)) node
  ; LOAD must reconstruct literals on every invocation, even in the
  ; process that compiled them. Keep the sealed bytes for such files.
  (let ((cache (dl-box code)) (replay (node "")))
    (when (/= (cp-host-root s) "")
      (if (= source dest) (progn (ci-io-error s "file-error" "output would replace source" (cp-path dest)) (progn0))
        (let ((octets (fo-file-encode s code replay)))
          (when (ci-ok s)
            (when (found replay) (dl-store cache (one "code" (one "frozen-file" octets))) (progn0))
            (let ((hex (sf-hex-octets s octets)))
              (when (ci-ok s) (cp-host-io s "write" dest "" hex) (progn0)))))))
    (when (ci-ok s)
      (let ((path (cp-path source)))
        (set-tag! (at cache 0) (tag (cf-file s "file-write-date" (one "args" path) path))))
      (ci-put (at s 13) dest (at cache 0)) (progn0)))
  (if (ci-ok s) (add (two "values" (cp-path dest) (ci-nil)) (ci-nil)) (ci-nil)))
(defun cp-load ((s node) (path str) (compile bool)) node
  (cp-load-to s path compile (cat (cp-stem path) ".lpc")))
(defun cp-load-to ((s node) (path str) (compile bool) (compiled str)) node
  (when (and (found (at s 53)) (not compile) (ci-ok s))
    (cp-checkpoint-load s path (at s 53)))
  (let* ((measure (and (= (tag s) "trace") (> (size (at s 40)) 0)))
         (start (if measure (sb-clock-raw 1) 0))
         (gc (if measure (sb-stat-raw 9) 0))
         (links (if measure (sb-stat-raw 10) 0))
         (emits (if measure (pos (at s 54)) 0))
         (units (if measure (pos (at s 44)) 0))
         (sites (if measure (pos (at s 45)) 0))
         (saved (at s 4)) (cache (cp-cache-for-load s path compile))
         (depth (pos (at s 16))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= path "") (ci-io-error s "file-error" path (cp-path path)))
          ((>= depth 64) (ci-unsupported s "load depth"))
          (else
            (move (at s 16) (+ 1 depth)) (move (at s 17) (+ 1 (pos (at s 17))))
            (when (= (tag s) "trace") (console "stderr" (cat3 (if compile "COMPILE " "LOAD ") path "\n")))
            (set-at! s 4 (ci-env saved "*package*" (ci-var s "*package*")))
            (set-at! s 4 (ci-env (at s 4) (if compile "*compile-file-pathname*" "*load-pathname*") (cp-path path)))
            (set-at! s 4 (ci-env (at s 4) (if compile "*compile-file-truename*" "*load-truename*") (cp-path path)))
            ; Explicit COMPILE-FILE output names need not end in .lpc.
            ; Retain the same trusted-root check and decoder on a fresh LOAD.
            (let* ((source (cond ((found cache) "") ((= (tag (sf-object s path)) "text") (cp-text (sf-object s path)))
                                 (else (ca-source s path))))
                   (binary (and (not compile) (not (found cache)) (>= (bytes source) 69)
                                (begins source "LPCF2")
                                (fold (i 5 69) (hex true)
                                  (and hex (repl-contains "0123456789abcdefABCDEF" (slice source i (+ i 1)))))))
                   (entries (if binary (cp-read-compiled s path) cache))
                   (v (if (ci-ok s) (cp-forms s path source compile entries) (ci-nil))))
              (when (and measure (not compile))
                (console "stderr"
                  (cat3 (cat4 "LOAD-STATS gc-ns=" (decimal (- (sb-stat-raw 9) gc))
                              " links=" (decimal (- (sb-stat-raw 10) links)))
                        (cat4 " emits=" (decimal (- (pos (at s 54)) emits))
                              " units=" (decimal (- (pos (at s 44)) units)))
                        (cat4 " sites=" (decimal (- (pos (at s 45)) sites)) " " (cat path "\n")))))
              (when (and measure (ci-ok s) (not compile))
                (console "stderr" (cat4 "LOAD-NS " (decimal (- (sb-clock-raw 1) start)) " " (cat path "\n"))))
              (when (= depth 0) (set-at! s 25 (dl-primary v)))
              (set-at! s 4 saved) (move (at s 16) depth)
              (cond ((not (ci-ok s)) (ci-nil))
                    (compile (cp-save-compiled s path compiled v))
                    (else (ci-yes))))))))
; Adapt the pathname/defaulting and three-value return of SBCL
; src/code/filesys.lisp RENAME-FILE. The backend is deliberately restricted
; to the image's two stores; a host file must never be renamed implicitly.
(defun cp-rename-namestring ((original str) (requested str)) str
  (let* ((merged (cp-merge requested original)) (old-file (cp-file original))
         (new-file (cp-file merged)) (old-dot (cp-after old-file 46)))
    (cond ((= new-file "") (cat merged old-file))
          ((and (= (cp-after new-file 46) 0) (> old-dot 1))
           (cat merged (slice old-file (- old-dot 1) (bytes old-file))))
          (else merged))))
(defun cp-rename-pathname? ((path str)) bool
  (and (/= path "") (not (repl-contains path "*"))
       (not (repl-contains path "?"))))
(defun cp-rename-store ((s node) (old str) (new str)) node
  (let* ((stream-store (at s 31)) (code-store (at s 13))
         (data (ci-get stream-store old)) (code (ci-get code-store old))
         (new-data (ci-get stream-store new))
         (new-code (ci-get code-store new)))
    (cond
      ((or (cp-present old) (cp-present new))
       (ci-error s "file-error" "rename outside image"))
      ((or (and (not (found data)) (not (found code)))
           (= (tag data) "directory") (= (tag new-data) "directory")
           (and (found data) (found code)))
       (ci-io-error s "file-error" old (cp-path old)))
      (else
        (unless (= old new)
          ; Remove either destination kind, then install the exact object.
          ; A failure checked above cannot mutate either name.
          (when (found new-data) (ci-put stream-store new (missing)) (progn0))
          (when (found new-code) (ci-put code-store new (missing)) (progn0))
          (if (found data) (progn (ci-put stream-store new data)
                                (ci-put stream-store old (missing)) (progn0))
            (progn (ci-put code-store new code)
                   (ci-put code-store old (missing)) (progn0))))
        (add (two "values" (cp-path new) (cp-path old)) (cp-path new))))))
(defun cp-invalidate-path ((s node) (path str)) unit
  (ci-put (at s 13) path (missing)) (ci-put (at s 31) path (missing)) (progn0))
(defun cp-rename ((s node) (args node)) node
  (if (/= (size args) 2) (ci-bad s "rename-file")
    (let* ((file (cf-text-view s (ci-arg args 0))) (target (cf-text-view s (ci-arg args 1)))
           (parsed (cp-as-path s target ""))
           (original (cp-text file)) (requested (if (cp-logical? parsed) (cp-name s parsed) (cp-text target))))
      (cond
        ((or (not (cp-rename-pathname? original))
             (not (cp-rename-pathname? requested))
             (sf-open? file) (sf-file? target))
         (ci-error s "file-error" "invalid rename pathname"))
        (else
         (let* ((old (cp-name s file)) (new (cp-rename-namestring old requested))
                (v (if (= (cp-host-root s) "") (cp-rename-store s old new)
                     (progn (cp-host-io s "rename" old new "")
                       (if (ci-ok s)
                         (progn (cp-invalidate-path s old) (cp-invalidate-path s new)
                           (add (two "values" (cp-path new) (cp-path old)) (cp-path new)))
                         (ci-nil))))))
           (when (and (ci-ok s) (cp-logical? parsed)) (set-at! v 0 parsed))
           (when (and (ci-ok s) (sf-file? file)) (set-at! file 2 (node new)))
           v))))))
; SBCL src/code/filesys.lisp DELETE-FILE on Unix leaves the stream open.
; This host buffers output until publication. Unlink the name if already
; published and detach the buffer so FINISH-OUTPUT/CLOSE cannot recreate it.
(defun cp-unlink-output ((s node) (stream node)) node
  (let ((path (get stream 2)))
    (cond ((= (get stream 4) "unlinked") (ci-io-error s "file-error" path (cp-path path)))
          (else
           (when (/= (cp-host-root s) "")
             (cp-host-io s (if (cp-present path) "delete" "check") path "" "") (progn0))
           (if (ci-ok s)
             (progn (cp-invalidate-path s path) (set-tag! (at stream 4) "unlinked") (ci-yes))
             (ci-nil))))))
; CLHS MAKE-PATHNAME directory constraints apply before traversing
; the filesystem. Preserve the pathname itself in the FILE-ERROR.
(defun cp-invalid-ascent? ((s node) (spec node)) bool
  (let* ((directory (at (cp-fields s spec) 1))
         (parts (if (ci-pair directory) (ci-pack s directory) (node "parts"))))
    (fold (i 1 (size parts)) (bad false)
      (or bad (and (ci-has " absolute wild-inferiors " (ci-kw (at parts (- i 1))))
                   (ci-has " up back " (ci-kw (at parts i))))))))
(defun cp-file-operation ((s node) (op str) (args node) (x node)) node
  (let* ((compile (= op "compile-file")) (saved (at s 4))
         (keys (if compile "output-file verbose print external-format" "verbose print if-does-not-exist external-format"))
         (stream (and (not compile) (sf-input-p x))))
    (cond ((not (sp-valid s args op 1 -1 keys)) (ci-nil))
          ((and (not stream) (not (cp-designator? x))) (cp-designator-error s op x))
          (else
           (let* ((path (if stream "" (cp-name s x)))
                  (verbose (ci-opt args 1 "verbose" (ci-var s (if compile "*compile-verbose*" "*load-verbose*"))))
                  (printing (ci-opt args 1 "print" (ci-var s (if compile "*compile-print*" "*load-print*"))))
                  (warnings (two "compilation-warnings" (ci-nil) (ci-nil))))
             (set-at! s 4 (ci-env (ci-env (ci-env saved "*package*" (ci-var s "*package*"))
                                "*readtable*" (ci-var s "*readtable*")) "%file-print" printing))
             (when compile (set-at! s 4 (ci-env (at s 4) "%file-warnings" warnings)))
             (when (and (ci-ok s) (found verbose) (dl-truth verbose))
               (ct-emit s (ci-var s "*standard-output*")
                        (cat3 (if compile "; compiling " "; loading ") (if stream "stream" path) "\n")))
             (let ((answer
                    (cond ((not (ci-ok s)) (ci-nil))
                          (stream (cp-stream-load s x))
                          ((and (not compile) (ci-null (ci-opt args 1 "if-does-not-exist" (ci-yes)))
                                (not (found (ci-get (at s 13) path))) (not (found (sf-object s path)))
                                (not (cp-present path))) (ci-nil))
                          ((not compile) (cp-load s path false))
                          (else
                            (let ((name (ce-call s (missing) (cr-atom s "cl:compile-file-pathname") args)))
                              (if (ci-ok s) (cp-load-to s path true (cp-name s name)) (ci-nil)))))))
               (set-at! s 4 saved)
               (when (and compile (= (tag answer) "values") (= (size answer) 3))
                 (set-at! answer 1 (at warnings 0)) (set-at! answer 2 (at warnings 1)))
               answer))))))
(defun cf-file ((s node) (op str) (args node) (x node)) node
  (let ((path (cp-text x)))
    (cond ((and (ci-has " pathname namestring host-namestring file-namestring directory-namestring " op) (/= (size args) 1))
           (ci-bad s op))
          ((and (ci-has " pathname namestring host-namestring file-namestring directory-namestring " op)
                (not (cp-designator? x)))
           (cp-designator-error s op x))
          ((and (ci-has " probe-file truename file-author file-write-date delete-file " op)
                (/= (size args) 1)) (ci-bad s op))
          ((and (= op "file-author") (not (cp-designator? x))) (cp-designator-error s op x))
          ((and (ci-has " probe-file truename file-author file-write-date delete-file " op)
                (dl-truth (cp-wild s (cp-fields s x) (ci-nil))))
           (ci-io-error s "file-error" "wild pathname" (cp-fields s x)))
          ((= op "file-author")
           (let* ((full (cp-name s x)) (owner (sb-host-string-raw 3 full)))
             (cond ((/= owner "") (dl-text owner))
                   ((or (cp-present full) (found (sf-object s full)) (found (ci-get (at s 13) full))) (ci-nil))
                   (else (ci-io-error s "file-error" full (cp-path full))))))
          ((= op "pathname") (cp-as-path s x ""))
          ((ci-has " logical-pathname logical-pathname-translations load-logical-pathname-translations translate-logical-pathname translate-pathname " op)
           (cp-logical-operation s op args x))
          ((= op "make-pathname") (cp-make s args))
          ((ci-has " pathname-directory pathname-name pathname-type pathname-host pathname-device pathname-version wild-pathname-p pathname-match-p " op)
           (cp-inspect s op args x))
          ((ci-has " namestring host-namestring file-namestring directory-namestring " op)
           (cp-namestring s op x))
          ((= op "merge-pathnames")
           (cond ((or (= (size args) 0) (> (size args) 3)) (ci-bad s op))
                 ((not (cp-designator? x)) (cp-designator-error s op x))
                 ((and (> (size args) 1) (not (cp-designator? (cf-text-view s (at args 1)))))
                  (cp-designator-error s op (at args 1)))
                 (else (cp-merge-fields s x args))))
          ((and (= op "truename") (= path "") (cp-designator? x)) (cp-path (cp-name s x)))
          ((= op "compile-file-pathname") (cp-compile-path s args x))
          ((= op "rename-file") (cp-rename s args))
          ((and (= op "directory") (not (sp-valid s args op 1 -1 "resolve-symlinks"))) (ci-nil))
          ((and (= op "directory") (not (cp-designator? x))) (cp-designator-error s op x))
          ((and (= op "directory") (cp-invalid-ascent? s x))
           (ci-io-error s "file-error" "invalid directory ascent" (cp-fields s x)))
          ((= op "directory")
           (if (repl-contains path ".lpc")
             (let ((vs (node "args")))
               (each (at s 13) (lambda ((bucket node)) unit
                 (each bucket (lambda ((b node)) unit
                   (when (and (found (at b 0)) (= (cp-dir (tag b)) (cp-dir (cp-name s x))))
                     (push! vs (cp-path (tag b)))))))) (dl-suffix vs 0))
             (sf-directory s x)))
          ((and (= op "delete-file") (sf-open? x) (sf-output-p x)) (cp-unlink-output s x))
          ((and (= op "delete-file") (/= (cp-host-root s) ""))
           (let ((full (cp-name s x)))
             (cp-host-io s "delete" full "" "")
             (if (ci-ok s) (progn (cp-invalidate-path s full) (ci-yes)) (ci-nil))))
          ((and (= op "delete-file") (found (sf-object s (cp-name s x))))
           (ci-put (at s 31) (cp-name s x) (missing)) (ci-yes))
          ((= op "delete-file")
           (if (found (ci-get (at s 13) (cp-name s x)))
             (progn (ci-put (at s 13) (cp-name s x) (missing)) (ci-yes)) (ci-unsupported s "delete outside image")))
          ((ci-has " load compile-file " op) (cp-file-operation s op args x))
          ((= path "") (ci-type-error s op))
          (else (let* ((full (cp-name s x)) (code (ci-get (at s 13) full)))
                  (cond ((= op "file-write-date")
                         (cond ((not (cp-rename-pathname? full)) (ci-io-error s "file-error" full (cp-path full)))
                               ((found code) (node (tag code)))
                               (else (cp-host-write-date s full))))
                        ((or (found code) (found (sf-object s full)) (cp-present full)) (cp-path full))
                        ((= op "probe-file") (ci-nil)) (else (ci-io-error s "file-error" full (cp-path full)))))))))
; A caller may request a larger finite budget for a trusted build or a
; smaller one for a diagnostic. The default and nested LOAD semantics stay.
(defun cp-step-limit ((text str)) str
  (require (and (> (bytes text) 0) (<= (bytes text) 10)
                (fold (i 0 (bytes text)) (ok true)
                  (and ok (<= 48 (byte-at text i)) (<= (byte-at text i) 57))))
           "step limit must be a positive decimal integer")
  (let ((limit (pos (node text))))
    (require (and (> limit 0) (<= limit 1000000000)) "step limit must be between 1 and 1000000000")
    (decimal limit)))
; A host invocation receives a sequence of Common Lisp forms on the
; standard input stream. These do not establish a file load context.
(defun cp-standard-input ((s node)) unit
  (let ((v (cp-forms s "<stdin>" (read-file "-") false (missing))))
    (set-at! s 25 (dl-primary v))))
; Load an optional compatibility file in the child before the selected
; source is read. Its definitions survive in that child. Reader bindings
; and status are the caller's again when we enter the original source.
(defun cp-retry-load ((s node) (file str)) unit
  (let* ((saved (at s 4)) (reader (sh-readtable (ci-nil) (ci-keyword s "upcase")))
         (scope (ci-env saved "*readtable*" reader))
         (pkg (ci-env scope "*package*" (ci-package s "common-lisp-user"))))
    (set-at! s 4 (ci-env pkg "*read-suppress*" (ci-nil)))
    (cp-load s file false)
    (set-at! s 4 saved)))
; The normal source checkpoint is before opening the file. A later
; READ-PRESERVING-WHITESPACE checkpoint retains the already-open stream
; and the completed top-level forms. Only its adapter is read from disk.
(defun cp-retry-at ((s node) (where str) (adapter str)) unit
  (console "stderr" (cat3 "Retry point before " where "\n"))
  (while (> (sb-attempt-raw) 0)
    (console "stderr" "Attempt failed. Press Return to retry, or q to quit.\n")
    (require (= (console "line" "") "\n") "retry cancelled"))
  (unless (= adapter "") (cp-retry-load s adapter)))
(defun cp-retry-source ((s node) (path str)) unit
  (let ((options (at s 51)))
    (set-tag! options "")
    (cp-retry-at s path (if (> (size options) 0) (get options 0) ""))))
; Advance only on an ordinary file read after the explicitly selected
; inner checkpoint. Save a file boundary, or the next form after one
; minute in the same file unless every form was requested. Never reread the original buffered input.
(defun cp-advance-read ((s node) (stream node) (idx node) (state node)) unit
  (let* ((path (get stream 2)) (now (sb-clock-raw 1)))
    (when (and (/= path (tag state))
               (or (> (size state) 3) (/= path (get state 1)) (>= (- now (pos (at state 2))) 60000000000)))
      (set-tag! (at state 1) path)
      (move (at state 2) now)
      (cp-advance s state (cat3 path " at byte " (tag idx)) (tag state)))))
; Retain the caller before cache lookup and FASL decoding. Nested loads
; belong to the same attempt, including any writes to the image cache.
(defun cp-checkpoint-load ((s node) (path str) (state node)) unit
  (let ((depth (pos (at s 16))))
    (when (and (< (pos (at state 1)) 0) (= path (tag state)))
      (move (at state 1) depth))
    (when (= depth (pos (at state 1))) (cp-advance s state path (get state 2)))))
; Cumulative counters also cover target streams outside LOAD. Compare
; snapshots in one worker lineage, excluding discarded attempts.
(defun cp-trace-work ((s node) (where str)) unit
  (when (and (= (tag s) "trace") (> (size (at s 40)) 0))
    (console "stderr"
      (cat3 (cat4 "WORK gc-ns=" (decimal (sb-stat-raw 9)) " links=" (decimal (sb-stat-raw 10)))
            (cat4 " emits=" (get s 54) " units=" (get s 44))
            (cat4 " sites=" (get s 45) " " (cat where "\n"))))))
(defun cp-advance ((s node) (state node) (where str) (adapter str)) unit
  (let ((sink (sb-advance-raw (pos (at state 0)))) (again (node "")))
    (move (at state 0) sink)
    (cp-trace-work s where)
    (console "stderr" (cat3 "Advanced checkpoint before " where "\n"))
    (while (> (sb-follow-raw sink) 0)
      (console "stderr" "Attempt failed. Press Return to retry, or q to quit.\n")
      (require (= (console "line" "") "\n") "retry cancelled")
      (set-tag! again "yes"))
    (when (and (found again) (/= adapter ""))
      (let ((options (at s 51)) (loads (at s 53)))
        (set-at! s 51 (missing)) (set-at! s 53 (missing))
        (cp-retry-load s adapter)
        (set-at! s 53 loads) (set-at! s 51 options)))))
(defun cp-retry-read ((s node) (stream node) (idx node)) unit
  (when (and (>= (size (at s 51)) 2) (sf-file? stream))
    (let ((spec (at (at s 51) 1)))
      (cond
        ((and (found spec) (= (tag spec) (get stream 2)) (>= (pos idx) (pos (at spec 0))))
         (set-tag! spec "")
         (cp-retry-at s (cat3 (get stream 2) " at byte " (tag idx)) (get spec 1))
         (when (= (size (at s 51)) 3)
           (let ((state (at (at s 51) 2)))
             (set-tag! (at state 1) (get stream 2))
             (move (at state 2) (sb-clock-raw 1)))))
        ((and (not (found spec)) (= (size (at s 51)) 3))
         (cp-advance-read s stream idx (at (at s 51) 2)))
        (else (progn0))))))
(defun cp-retry-read-options ((s node) (spec node)) unit
  (when (or (found spec) (found (at spec 0)) (found (at spec 1)))
    (require (and (found spec) (found (at spec 1)) (/= (tag spec) (get spec 1)))
             "expected separate --retry-read and --retry-read-load paths")
    (unless (found (at spec 0)) (set-at! spec 0 (iv-num 0)))
    (require (and (integer? (get spec 0)) (>= (pos (at spec 0)) 0)) "invalid --retry-offset")
    (when (= (size (at s 51)) 0) (put (at s 51) ""))
    (push! (at s 51) spec)))
; Read in the saved parent before forking so the next request survives a
; failed worker, even when getline has buffered several lines from a pipe.
; Promotion transfers ownership of the status pipe to the successful child.
(defun cp-work-session ((s node)) unit
  (let ((sink (sb-advance-raw -1)) (last (node "ok")) (done (missing)))
    (while (not (found done))
      (console "stderr" "SESSION-READY\n")
      (let ((line (console "line" "")))
        (cond
          ((or (= line "") (= line ":quit\n"))
           (require (= (tag last) "ok") "session ended after failed request")
           ; Finish as an ordinary worker so the supervisor observes success
           ; only after the image has flushed output and exited normally.
           (require (< (sb-follow-raw sink) 0) "session close failed")
           (set-tag! done "yes"))
          ((= line "\n") (progn0))
          ((> (sb-follow-raw sink) 0)
           (set-tag! last "failed")
           (console "stderr" "SESSION-ROLLBACK\n") (progn0))
          (else
            (let ((v (cp-forms s "<session>" line false (missing))))
              (when (ci-ok s) (print (ci-print-value s (dl-primary v) true 0)))
              (unless (ci-ok s) (cp-diagnose s "<session>" 0) (error "session request failed"))
              (require (= (sb-advance-raw sink) sink) "session promotion failed")
              (set-tag! last "ok")
              (cp-trace-work s "commit")
              (console "stderr" "SESSION-COMMIT\n") (progn0))))))))
; Only an explicitly configured SB-COLD host owns build subprocesses.
; The worker inherits the loaded compiler, but cannot fork more workers.
(defun cp-worker-config ((s node) (limit node)) unit
  (require (and (found (ci-get (at s 21) "sbcl-source-host")) (/= (cp-host-root s) "")
                (integer? (tag limit)) (> (pos limit) 0) (<= (pos limit) 64))
           "--xc-workers requires --sbcl-source-host, --build-root and 1..64 jobs")
  (ci-put (at s 21) "xc-workers" (two "parent" limit (iv-num 0)))
  (cf-register s "xc-worker" "sb-cold::posix-fork sb-cold::posix-wait sb-cold::getpid sb-cold::exit-subprocess sb-cold::exit-process sb-cold::lispect-worker-limit"))
(defun cp-fork-worker ((s node) (state node) (active node)) node
  (cond ((or (/= (tag state) "parent") (>= (pos active) (pos (at state 0))))
         (ci-error s "error" "no free cold worker"))
        ((found (at s 51)) (ci-error s "error" "select a retry point before PARALLEL-MAKE-HOST-2"))
        (else
         (let ((pid (sb-worker-raw -2)))
           (cond ((< pid 0) (ci-error s "error" "fork failed"))
                 ((= pid 0) (set-tag! state "child") (move active 0) (iv-num 0))
                 (else (move active (+ 1 (pos active))) (iv-num pid)))))))
(defun cp-wait-worker ((s node) (active node)) node
  (if (= (pos active) 0) (ci-error s "error" "no cold worker to wait for")
    (let ((wait-word (sb-worker-raw -3)))
      (if (< wait-word 0) (ci-error s "error" "waitpid failed")
        (progn (move active (- (pos active) 1))
               (two "values" (iv-num (shr wait-word 32)) (iv-num (logand wait-word 4294967295))))))))
(defun cp-worker-call ((s node) (op str) (args node)) node
  (let* ((state (ci-get (at s 21) "xc-workers")) (active (at state 1))
         (sub (= op "sb-cold::exit-subprocess")))
    (cond ((or sub (= op "sb-cold::exit-process"))
           (if (and (= (size args) 1) (= sub (= (tag state) "child")) (= (pos active) 0)
                    (integer? (get args 0)) (>= (pos (at args 0)) 0) (< (pos (at args 0)) 256))
             (iv-num (sb-worker-raw (pos (at args 0)))) (ci-bad s op)))
          ((/= (size args) 0) (ci-bad s op))
          ((= op "sb-cold::getpid") (iv-num (sb-worker-raw -1)))
          ((= op "sb-cold::lispect-worker-limit") (at state 0))
          ((= op "sb-cold::posix-fork") (cp-fork-worker s state active))
          ((= op "sb-cold::posix-wait") (cp-wait-worker s active))
          (else (ci-bad s op)))))
(defun cp-main () unit
  ; Match the physical paths used by the build root, including macOS /var.
  (let* ((s (ci-image)) (later (two "" (missing) (missing))) (advance (missing)) (every (missing)) (session (missing)) (workers (missing)) (input (node "")) (check (node "")) (evals (node ""))
         (pwd (repl-trim (get (run-process (one "/bin/pwd" (node "-P")) "") 0))))
    (when (fold (i 0 (argc)) (selected false) (or selected (= (arg i) "--sbcl-source-host")))
      (ci-put (at s 21) "sbcl-source-host" (ci-yes))
      (push! (at s 40) (iv-num 0)) ; retained bytes
      (unless (fold (i 0 (argc)) (off false) (or off (= (arg i) "--no-host-reductions")))
        (push! (at s 40) (iv-num 0)) ; tally invocations
        (push! (at s 40) (iv-num 0))) ; nested dispatch sites
      (sn-clear-code-cache s))
    (cf-init s)
    (ci-global s "*default-pathname-defaults*" (cp-path (cat pwd "/")))
    (fold (i 0 (argc)) (dummy 0)
      (let ((a (arg i)))
        (cond ((= a "--sbcl-source-host") (progn0))
              ((= a "--no-host-reductions")
               (require (> (size (at s 40)) 0) "--no-host-reductions requires --sbcl-source-host"))
              ((begins a "--xc-workers=")
               (require (and (> (bytes a) 13) (not (found workers))) "expected one worker count")
               (set-tag! workers (slice a 13 (bytes a))))
              ((= a "--work-session") (set-tag! session "yes"))
              ((= a "--continue-load") (set-tag! (at s 15) "1"))
              ((begins a "--retry-loads-from=")
               (require (and (> (bytes a) 19) (not (found (at s 53)))) "expected one starting LOAD path")
               (set-at! s 53 (two (cp-merge (slice a 19 (bytes a)) (cat pwd "/")) (iv-num -1) (iv-num -1))))
              ((= a "--retry-each-form") (set-tag! every "yes"))
              ((begins a "--retry-advance=")
               (require (and (> (bytes a) 16) (not (found advance))) "expected one checkpoint adapter")
               (set-tag! advance (cp-merge (slice a 16 (bytes a)) (cat pwd "/"))))
              ((begins a "--retry-read=")
               (require (and (> (bytes a) 13) (not (found later))) "expected one retry read path")
               (set-tag! later (cp-merge (slice a 13 (bytes a)) (cat pwd "/"))))
              ((begins a "--retry-offset=")
               (require (and (> (bytes a) 15) (not (found (at later 0)))) "expected one retry offset")
               (set-at! later 0 (node (slice a 15 (bytes a)))))
              ((begins a "--retry-read-load=")
               (require (and (> (bytes a) 18) (not (found (at later 1)))) "expected one retry read adapter")
               (set-at! later 1 (node (cp-merge (slice a 18 (bytes a)) (cat pwd "/")))))
              ((begins a "--retry-load=")
               (require (and (> (bytes a) 13) (= (size (at s 51)) 0)) "expected one nonempty retry load")
               (put (at s 51) (cp-merge (slice a 13 (bytes a)) (cat pwd "/"))))
              ((begins a "--retry-source=")
               (require (and (> (bytes a) 15) (= (get s 51) "")) "expected one nonempty retry source")
               (set-tag! (at s 51) (cp-merge (slice a 15 (bytes a)) (cat pwd "/"))))
              ((= a "--require-true") (set-tag! check "t"))
              ((= a "--trace") (set-tag! s "trace"))
              ((begins a "--eval-step-limit=") (set-tag! (at s 43) (cp-step-limit (slice a 18 (bytes a)))))
              ((begins a "--step-limit=") (set-tag! (at s 34) (cp-step-limit (slice a 13 (bytes a)))))
              ((begins a "--build-root=") (cp-host-config s (slice a 13 (bytes a))))
              ((begins a "--eval=") (put evals (slice a 7 (bytes a))))
              (else (require (not (found input)) "expected one entry file") (set-tag! input a))) 0))
    (when (> (size (at s 51)) 0)
      (require (and (/= (get s 51) "") (/= (get (at s 51) 0) (get s 51)))
               "--retry-load requires a different --retry-source"))
    (when (found workers)
      (require (and (not (found later)) (not (found advance)) (not (found session)) (not (found (at s 53))))
               "XC workers support a single --retry-source before the worker group")
      (cp-worker-config s workers))
    (cp-retry-read-options s later)
    (when (found every) (require (found advance) "--retry-each-form needs --retry-advance"))
    (when (and (found advance) (not (found (at s 53))))
      (require (and (found later) (/= (tag advance) (tag later))
                    (/= (tag advance) (get later 1)) (/= (tag advance) (get (at s 51) 0)))
               "--retry-advance needs --retry-read and a separate adapter")
      (let ((state (add (two (tag advance) (iv-num -1) (missing)) (iv-num 0))))
        (when (found every) (push! state (ci-yes)))
        (push! (at s 51) state)))
    (when (found (at s 53))
      (require (and (= (get s 51) "") (not (found later))) "choose LOAD or source/stream retry")
      (require (/= (tag advance) (get s 53)) "choose a separate LOAD repair adapter")
      (push! (at s 53) advance)
      (when (found every) (push! (at s 53) (ci-yes))))
    (when (or (found (at s 53)) (/= (get s 51) "") (found later))
      (require (and (/= (tag input) "--stdin") (/= (tag input) "-") (= (get s 15) "0"))
               "retry requires a file or --eval and stop on error"))
    (when (found session)
      (require (and (not (found (at s 53))) (= (get s 51) "") (not (found later))
                    (/= (tag input) "--stdin") (/= (tag input) "-") (= (get s 15) "0"))
               "work session needs dedicated stdin and stop on error without retry options"))
    (require (or (found session) (found input) (> (size evals) 0)) "usage: lispect-cl [--work-session] [--trace] [--sbcl-source-host [--no-host-reductions] [--xc-workers=N]] [--continue-load] [--retry-loads-from=FILE [--retry-advance=ADAPTER [--retry-each-form]]] [--retry-source=FILE [--retry-load=ADAPTER]] [--retry-read=FILE --retry-read-load=ADAPTER [--retry-offset=N] [--retry-advance=ADAPTER [--retry-each-form]]] [--require-true] [--build-root=DIR] [--step-limit=N] [--eval-step-limit=N] [FILE | --stdin] [--eval=FORM]")
    (when (found input)
      (if (or (= (tag input) "--stdin") (= (tag input) "-"))
        (cp-standard-input s)
        (progn (cp-load s (cp-merge (tag input) (cat pwd "/")) false) (progn0))))
    (each evals (lambda ((form node)) unit
      (when (ci-ok s)
        (let ((v (cp-forms s "<eval>" (tag form) false (missing))))
          (when (ci-ok s) (print (ci-print-value s (dl-primary v) true 0)))))))
    (unless (ci-ok s) (cp-diagnose s (tag input) 0))
    (when (and (found session) (= (get s 10) "0"))
      (when (and (found check) (ci-null (at s 25))) (error "entry file returned NIL"))
      (cp-work-session s))
    (when (= (tag s) "trace") (console "stderr" (cat4 "files " (get s 17) " errors " (cat (get s 10) "\n"))))
    (when (= (tag s) "trace")
      (console "stderr" (cat4 "native components " (get s 44) " dynamic operand sites " (cat (get s 45) "\n"))))
    (when (and (= (tag s) "trace") (sn-host-reductions? s))
      (console "stderr" (cat4 "host tally calls " (get (at s 40) 1)
                              " nested sites " (cat (get (at s 40) 2) "\n"))))
    (cp-trace-work s "exit")
    (unless (= (get s 10) "0") (error (cat "image errors: " (get s 10))))
    (when (and (not (found session)) (found check) (ci-null (at s 25))) (error "entry file returned NIL"))))
(cp-main)
