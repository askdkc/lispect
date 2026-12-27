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
(defun cp-name ((s node) (x node)) str (cp-merge (cp-text (cf-text-view s x)) (cp-text (cf-text-view s (ci-var s "*default-pathname-defaults*")))))
(defun cp-present ((name str)) bool
  (= (tag (run-process (two "/bin/test" (node "-e") (node name)) "")) "0"))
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
; SBCL FILE-WRITE-DATE delegates to QUERY-FILE-SYSTEM and signals
; FILE-ERROR on nonexistent/wild paths. Darwin and GNU stat differ.
(defun cp-stat-date ((path str) (format str) (option str)) node
  (run-process (add (add (two "/usr/bin/stat" (node "-L") (node option))
                         (node format)) (node path)) ""))
(defun cp-stat-timestamp ((reply node)) str
  (let ((value (repl-trim (get reply 0))))
    (if (and (= (tag reply) "0") (integer? value)) value "")))
(defun cp-host-write-date ((s node) (path str)) node
  (let* ((darwin (cp-stat-timestamp (cp-stat-date path "%m" "-f")))
         (value (if (= darwin "") (cp-stat-timestamp (cp-stat-date path "%Y" "-c")) darwin)))
    (if (= value "") (ci-error s "file-error" path)
      (dl-add (node value) (iv-num (sp-epoch))))))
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
(defun cp-make ((s node) (args node)) node
  (let* ((defaults (cp-text (ci-opt args 0 "defaults" (ci-nil)))) (dir (ci-opt args 0 "directory" (ci-nil)))
         (name (ci-opt args 0 "name" (dl-text (cp-file (cp-stem defaults)))))
         (typ (ci-opt args 0 "type" (if (> (cp-after defaults 46) (cp-after defaults 47))
                 (dl-text (slice defaults (cp-after defaults 46) (bytes defaults))) (ci-nil))))
         (prefix (cond ((= (tag dir) "text") (get dir 0))
                       ((ci-pair dir)
                        (let ((parts (ci-pack s (ci-cdr dir))))
                          (fold (i 0 (size parts)) (v (if (= (ci-kw (ci-car dir)) "absolute") "/" ""))
                            (cat3 v (cp-directory-component s (at parts i)) "/"))))
                       (else (cp-dir defaults)))))
    (cp-path (cat3 prefix (if (= (ci-kw name) "wild") "*" (cp-text name))
              (if (ci-null typ) "" (cat "." (cp-text typ)))))))
(defun cp-diagnose ((s node) (name str) (position i64)) unit
  (let* ((transfer (at s 5)) (v (at transfer 1)))
    (console "stderr" (cat4 name "@" (decimal position)
      (cat4 " " (tag transfer) " " (cat (ci-show v false 0) "\n"))))
    (move (at s 10) (+ 1 (pos (at s 10))))
    (set-at! s 5 (missing))))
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
              (sn-process-file s code form false 0)
              (progn (dl-store v (sx-load s form)) (progn0))))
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
          (if (ci-ok s) (fo-file-thaw s octets) (ci-nil))) (ci-nil)))))
(defun cp-cache-for-load ((s node) (path str) (compile bool)) node
  (let ((cached (ci-get (at s 13) path)))
    (if (and (not compile) (not (found cached)) (cp-compiled-path? path) (cp-present path))
      (cp-read-compiled s path) cached)))
(defun cp-save-compiled ((s node) (source str) (dest str) (code node)) node
  (when (/= (cp-host-root s) "")
    (if (not (cp-compiled-path? dest)) (progn (ci-unsupported s "persistent compiled file extension") (progn0))
      (let ((octets (fo-file-freeze s code)))
        (when (ci-ok s)
          (let ((hex (sf-hex-octets s octets)))
            (when (ci-ok s) (cp-host-io s "write" dest "" hex) (progn0)))))))
  (when (ci-ok s)
    (set-tag! code (tag (cf-file s "file-write-date" (node "") (cp-path source))))
    (ci-put (at s 13) dest code) (progn0))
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
          ((= path "") (ci-error s "file-error" path))
          ((>= depth 64) (ci-unsupported s "load depth"))
          (else
            (move (at s 16) (+ 1 depth)) (move (at s 17) (+ 1 (pos (at s 17))))
            (when (= (tag s) "trace") (console "stderr" (cat3 (if compile "COMPILE " "LOAD ") path "\n")))
            (set-at! s 4 (ci-env saved "*package*" (ci-var s "*package*")))
            (set-at! s 4 (ci-env (at s 4) (if compile "*compile-file-pathname*" "*load-pathname*") (cp-path path)))
            (set-at! s 4 (ci-env (at s 4) (if compile "*compile-file-truename*" "*load-truename*") (cp-path path)))
            (let ((v (cp-forms s path (cond ((found cache) "") ((= (tag (sf-object s path)) "text") (cp-text (sf-object s path))) (else (ca-source s path))) compile cache)))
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
       (ci-error s "file-error" old))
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
    (let* ((file (ci-arg args 0)) (target (ci-arg args 1))
           (original (cp-text file)) (requested (cp-text target)))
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
           (when (and (ci-ok s) (sf-file? file)) (set-at! file 2 (node new)))
           v))))))
(defun cf-file ((s node) (op str) (args node) (x node)) node
  (let ((path (cp-text x)))
    (cond ((and (ci-has " pathname namestring file-namestring directory-namestring " op) (/= (size args) 1))
           (ci-bad s op))
          ((and (ci-has " pathname namestring file-namestring directory-namestring " op)
                (not (or (= (tag x) "path") (= (tag x) "text") (sf-file? x))))
           (ci-type-error s op))
          ((= op "pathname") (if (= (tag x) "path") x (cp-path path)))
          ((= op "make-pathname") (cp-make s args))
          ((= op "pathname-directory") (cp-directory-list s path))
          ((= op "pathname-name") (dl-text (cp-file (cp-stem path))))
          ((= op "pathname-type")
           (let ((i (cp-after path 46))) (if (<= i (cp-after path 47)) (ci-nil) (dl-text (slice path i (bytes path))))))
          ((= op "namestring") (dl-text path))
          ((= op "directory-namestring") (dl-text (cp-dir path)))
          ((= op "file-namestring") (dl-text (cp-file path)))
          ((= op "merge-pathnames") (cp-path (cp-merge path (cp-text (if (> (size args) 1) (at args 1) (ci-var s "*default-pathname-defaults*"))))))
          ((= op "compile-file-pathname") (cp-compile-path s args x))
          ((= op "rename-file") (cp-rename s args))
          ((= op "directory")
           (if (repl-contains path ".lpc")
             (let ((vs (node "args")))
               (each (at s 13) (lambda ((bucket node)) unit
                 (each bucket (lambda ((b node)) unit
                   (when (and (found (at b 0)) (= (cp-dir (tag b)) (cp-dir (cp-name s x))))
                     (push! vs (cp-path (tag b)))))))) (dl-suffix vs 0))
             (sf-directory s x)))
          ((and (= op "delete-file") (/= (cp-host-root s) ""))
           (let ((full (cp-name s x)))
             (cp-host-io s "delete" full "" "")
             (if (ci-ok s) (progn (cp-invalidate-path s full) (ci-yes)) (ci-nil))))
          ((and (= op "delete-file") (found (sf-object s (cp-name s x))))
           (ci-put (at s 31) (cp-name s x) (missing)) (ci-yes))
          ((= op "delete-file")
           (if (found (ci-get (at s 13) (cp-name s x)))
             (progn (ci-put (at s 13) (cp-name s x) (missing)) (ci-yes)) (ci-unsupported s "delete outside image")))
          ((= path "") (ci-type-error s op))
          ((= op "load") (cp-load s (cp-name s x) false))
          ((= op "compile-file")
           (let ((name (ce-call s (missing) (cr-atom s "cl:compile-file-pathname") args)))
             (if (ci-ok s) (cp-load-to s (cp-name s x) true (cp-name s name)) (ci-nil))))
          (else (let* ((full (cp-name s x)) (code (ci-get (at s 13) full)))
                  (cond ((= op "file-write-date")
                         (cond ((not (cp-rename-pathname? full)) (ci-error s "file-error" full))
                               ((found code) (node (tag code)))
                               ((cp-present full) (cp-host-write-date s full))
                               ; Image-local streams have no persistent timestamp yet.
                               ((found (sf-object s full)) (ci-nil))
                               (else (ci-error s "file-error" full))))
                        ((or (found code) (found (sf-object s full)) (cp-present full)) (cp-path full))
                        ((= op "probe-file") (ci-nil)) (else (ci-error s "file-error" full))))))))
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
(defun cp-main () unit
  ; Match the physical paths used by the build root, including macOS /var.
  (let* ((s (ci-image)) (later (two "" (missing) (missing))) (advance (missing)) (every (missing)) (session (missing)) (input (node "")) (check (node "")) (evals (node ""))
         (pwd (repl-trim (get (run-process (one "/bin/pwd" (node "-P")) "") 0))))
    (when (fold (i 0 (argc)) (selected false) (or selected (= (arg i) "--sbcl-source-host")))
      (ci-put (at s 21) "sbcl-source-host" (ci-yes))
      (push! (at s 40) (iv-num 0)) (sn-clear-code-cache s))
    (cf-init s)
    (ci-global s "*default-pathname-defaults*" (cp-path (cat pwd "/")))
    (fold (i 0 (argc)) (dummy 0)
      (let ((a (arg i)))
        (cond ((= a "--sbcl-source-host") (progn0))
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
    (require (or (found session) (found input) (> (size evals) 0)) "usage: lispect-cl [--work-session] [--trace] [--sbcl-source-host] [--continue-load] [--retry-loads-from=FILE [--retry-advance=ADAPTER [--retry-each-form]]] [--retry-source=FILE [--retry-load=ADAPTER]] [--retry-read=FILE --retry-read-load=ADAPTER [--retry-offset=N] [--retry-advance=ADAPTER [--retry-each-form]]] [--require-true] [--build-root=DIR] [--step-limit=N] [--eval-step-limit=N] [FILE | --stdin] [--eval=FORM]")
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
    (cp-trace-work s "exit")
    (unless (= (get s 10) "0") (error (cat "image errors: " (get s 10))))
    (when (and (not (found session)) (found check) (ci-null (at s 25))) (error "entry file returned NIL"))))
(cp-main)
