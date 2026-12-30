; Darwin release packer for the runtime shared libraries of the Emacs
; port. Only the packager reads the local files specified by libraries.
; Consume their Mach-O load commands in process. System libraries remain
; in the dyld shared cache. All other references become loader-relative.
(defun ed-platform ((s str)) bool (or (begins s "/usr/lib/") (begins s "/System/Library/")))
(defun ed-dylib ((cmd i64)) bool
  (or (= cmd 12) (= cmd 13) (= cmd 2147483672) (= cmd 2147483679) (= cmd 2147483683)))
(defun ed-local-name ((s str)) str
  (let ((name (eb-base s)))
    (require (and (dialect-suffix name ".dylib") (> (bytes name) 6)) (cat "Invalid library: " s))
    (eb-relative name) name))
(defun ed-resolve ((owner str) (path str)) str
  (cond ((begins path "/opt/homebrew/") path)
        ((or (begins path "@rpath/") (begins path "@loader_path/"))
         (eb-path (eb-parent owner) (ed-local-name path)))
        (else (error (cat "Unsupported runtime library reference: " path)) "")))
(defun ed-register ((queue node) (path str)) str
  (let* ((name (ed-local-name path)) (old (lookup queue name)) (real (eb-root path)))
    (require (and (begins real "/opt/homebrew/Cellar/") (eb-file real))
             (cat "Expected a Homebrew runtime library: " path))
    (if (found old)
      (require (or (= (get old 0) real) (= (eb-sha real) (eb-sha (get old 0))))
               (cat "Conflicting runtime libraries: " name))
      (push! queue (one name (node real))))
    name))
(defun ed-load ((queue node) (source0 str) (main bool) (line0 str) (kind i64)) str
  (let* ((offset (lk-word line0 8))
         (path (lk-string line0 offset (- (mo-n line0) offset))))
    (require (= offset 24) "Unsupported dylib load command")
    (if (and (/= kind 13) (ed-platform path)) line0
      (let* ((name (cond ((= kind 13) (tag (lookup queue (ed-local-name path))))
                         (main (ed-local-name path))
                         (else (ed-register queue (ed-resolve source0 path)))))
             (link (cat (if main "@loader_path/../Frameworks/" "@loader_path/") name))
             (encoded (mo-aligned (mo-cstr link) 8)))
        (require (/= name "") (cat "Library install name mismatch: " path))
        (cat3 (mo-w2 kind (+ 24 (mo-n encoded))) (lk-bytes line0 8 16) encoded)))))
(defun ed-section-offset ((s str) (room i64)) i64
  (let ((n (lk-word s 64)))
    (require (= (mo-n s) (+ 72 (* 80 n))) "Invalid segment header")
    (fold (i 0 n) (first room)
      (let ((offset (lk-word s (+ 120 (* i 80)))))
        (if (> offset 0) (dt-min first offset) first)))))
(defun ed-image ((queue node) (source0 str) (main bool)) str
  (let* ((hex (console "read-hex" source0)) (limit (mo-n hex)) (cmds (node "")) (n (lk-word hex 16))
         (size0 (lk-word hex 20)) (end (+ 32 size0)) (room (iv-num limit)))
    (require (and (> limit 32) (= (lk-word hex 0) 4277009103) (= (lk-word hex 4) 16777228)
                  (= (lk-word hex 12) (if main 2 6)) (<= end limit) (> n 0) (< n 4096))
             (cat "Expected a thin Darwin ARM64 image: " source0))
    (require (= end
      (fold (i 0 n) (p 32)
        (let* ((kind (lk-word hex p)) (size1 (lk-word hex (+ p 4)))
               (line0 (lk-bytes hex p size1)))
          (require (and (>= size1 8) (<= (+ p size1) end) (= (rem size1 8) 0)) "Invalid load command")
          (when (= kind 25) (move room (ed-section-offset line0 (pos room))))
          (cond
            ((ed-dylib kind) (put cmds (ed-load queue source0 main line0 kind)))
            ; Rpaths were resolved to adjacent files above.
            ((= kind 2147483676) (progn0))
            (else (put cmds line0)))
          (+ p size1)))) "Inconsistent load command count")
    (let* ((body (join cmds "")) (used (+ 32 (mo-n body))) (tail (dt-max used end)))
      (require (and (<= tail (pos room)) (< (pos room) limit)
                    (or (<= used end) (= (lk-bytes hex end (- used end)) (mo-zeros (- used end)))))
               (cat "Insufficient validated header space: " source0))
      (cat4 (lk-bytes hex 0 16) (mo-w2 (size cmds) (mo-n body))
            (cat (lk-bytes hex 24 8) (mo-pad body (- tail 32)))
            (eb-tail hex (* tail 2))))))
(defun ed-sign ((path str)) unit
  (let ((sign (eb-cmd "/usr/bin/codesign" (eb-words "--force --sign - --timestamp=none")))
        (verify (eb-cmd "/usr/bin/codesign" (eb-words "--verify --strict"))))
    (put sign path) (eb-exec sign) (put verify path) (eb-exec verify)))
(defun ed-write ((path str) (hex str)) unit
  (require (= (console "write-executable-new" (eb-pair path hex)) (decimal (mo-n hex)))
           (cat "Cannot stage runtime image: " path))
  (ed-sign path))
(defun ed-license ((out str) (path str)) str
  (let* ((fields (eb-split (eb-tail path (bytes "/opt/homebrew/Cellar/")) 47))
         (version (eb-path (get fields 0) (get fields 1)))
         (root (eb-path "/opt/homebrew/Cellar" version)) (licenses (eb-path (eb-path out "licenses") version)))
    (unless (eb-dir licenses)
      (eb-mkdir licenses)
      (each (eb-tree root) (lambda ((entry node)) unit
        (let ((file (tag entry)))
          (when (and (or (begins file "COPYING") (begins file "LICENSE") (begins file "NOTICE")
                         (begins file "AUTHORS") (begins file "COPYRIGHT"))
                     (eb-file (eb-path root file)))
            (eb-copy (eb-path root file) (eb-path licenses file)))))))
    version))
(defun ed-package ((manifest str) (out str)) unit
  (let ((queue (node "")) (rows (node "")) (p (iv-num 0)))
    (require (eb-missing out) "Choose a new runtime directory")
    (eb-mkdir out)
    (each (eb-rows manifest) (lambda ((row node)) unit
      (let ((path (eb-tail (tag row) 4)))
        (require (begins (tag row) "lib ") "Invalid library manifest")
        (unless (ed-platform path) (ed-register queue path) (progn0)))))
    (while (< (pos p) (size queue))
      (let* ((entry (at queue (pos p))) (path (get entry 0)) (name (tag entry))
             (version (ed-license out path)) (dest (eb-path out name)))
        (ed-write dest (ed-image queue path false))
        (put rows (cat4 name " " (eb-sha dest) (cat " " version))) (tick p)))
    (eb-write (eb-path out "libraries") (eb-text rows))
    (print (cat3 "Packaged " (tag p) " Darwin runtime libraries"))))
(cond
  ((and (= (argc) 3) (= (arg 0) "package")) (ed-package (arg 1) (arg 2)))
  ((and (= (argc) 3) (= (arg 0) "relocate"))
   (ed-write (arg 2) (ed-image (node "") (arg 1) true)))
  (else (error "Expected package LIBRARIES DIR or relocate LOCAL_EXECUTABLE OUTPUT")))
