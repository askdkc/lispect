(defun px-wrappers () node
  (read-all "
      (dynlib_open ((path link)) foreign-result dlopen)
      (dynlib_open_for_eln ((path link)) foreign-result dlopen)
      (dynlib_sym ((h link) (sym link)) foreign-result dlsym)
      (dynlib_func ((h link) (sym link)) foreign-result dlfunc)
      (dynlib_error () foreign-result dlerror)
      (dynlib_close ((h link)) i64 dlclose)"))

; Translate the POSIX branch of dynlib.c and Darwin terminfo.c. The ABI
; table describes the external types. Parse the call operands from C.
(defun px-call ((p node) (callee str)) str
  (cc-expect p callee) (cc-expect p "(")
  (let ((args (node "")))
    (put args (cat "host_" callee))
    (unless (cc-eat p ")")
      (let ((done (node "")))
        (while (not (found done))
          (if (= (cc-look p) "RTLD_LAZY")
            (let ((flags (cc-env "")))
              (push! flags (one "RTLD_LAZY" (iv-num 1)))
              (push! flags (one "RTLD_GLOBAL" (iv-num 8)))
              (put args (iv-text (cc-expr p flags 1))))
            (put args (cc-ident (cc-take p))))
          (if (cc-eat p ")") (set-tag! done "yes") (cc-expect p ",")))))
    (cat3 "(" (join args " ") ")")))
(defun px-wrapper ((src str) (row node)) unit
  (let* ((name (head row)) (p (cc-tokens (cc-routine src (cat3 "\n" name " ("))))
         (fn (get row 3)))
    (cc-expect p "return")
    (when (= name "dynlib_func")
      (cc-expect p "(") (cc-expect p "dynlib_function_ptr") (cc-expect p ")"))
    (let ((call (px-call p fn)))
      (print (cat4 "(defun lp_" name " " (cat4 (iv-text (at row 1)) " " (get row 2) "")))
      (if (cc-eat p "==")
        (progn (cc-expect p "0") (print (cat3 "  (if (= " call " 0) 1 0))")))
        (print (cat3 "  " call ")")))
      (cc-expect p ";") (require (= (cc-look p) "") "core: trailing POSIX statements"))))

(defun px-translate ((dir str)) unit
  (let* ((src (cc-source dir "dynlib.c"))
         (posix (slice src (cc-find src "#elif defined HAVE_UNISTD_H" 0) (bytes src)))
         (term (cc-tokens (cc-routine (cc-source dir "terminfo.c") "\ntparam ("))))
    (each (px-wrappers)
      (lambda ((row node)) unit (px-wrapper posix row)))
    ; The wrapper supplies a private, 32-byte Dl_info scratch area.
    (require (repl-contains posix "dladdr (ptr, &info) && info.dli_fname && info.dli_sname")
             "core: unexpected dladdr contract")
    (print "(defun lp_dynlib_addr ((fn link) (path (borrow-mut 8)) (sym (borrow-mut 8))
                          (info (borrow-mut 32))) i64
  (lp_mem_write path 8 0 0)
  (lp_mem_write sym 8 0 0)
  (when (/= (host_dladdr fn info) 0)
    (let* ((file (lp_mem_read info 32 0)) (name (lp_mem_read info 32 16)))
      (when (and (/= file 0) (/= name 0))
        (lp_mem_write path 8 0 file)
        (lp_mem_write sym 8 0 name))))
  0)")
    (each (cc-tokens "char *temp; if (outstring || len) emacs_abort (); temp =")
      (lambda ((token node)) unit (cc-expect term (tag token))))
    (let ((call (px-call term "tparm")))
      (each (cc-tokens "; return xstrdup (temp);")
        (lambda ((token node)) unit (cc-expect term (tag token))))
      (require (= (cc-look term) "") "core: trailing tparam statements")
      (print (cat3 "(defun lp_tparam ((string link) (outstring link) (len i64)
                   (arg1 i64) (arg2 i64) (arg3 i64) (arg4 i64)) owned
  (when (or (/= outstring 0) (/= (logand len 4294967295) 0)) (host_emacs_abort))
  (lp_xstrdup " call "))")))))

; The public symbols have fixed C signatures. Check them before erasing
; the internal types. In particular the hidden fourth argument is never
; a user-selected pointer or length.
(defun px-interface ((src str)) unit
  (let* ((defs (read-all src)) (rows (px-wrappers)))
    (push! rows (at (read-all "(dynlib_addr ((fn link) (path (borrow-mut 8))
                        (sym (borrow-mut 8)) (info (borrow-mut 32))) i64)") 0))
    (push! rows (at (read-all "(tparam ((string link) (outstring link) (len i64)
                         (arg1 i64) (arg2 i64) (arg3 i64) (arg4 i64)) owned)") 0))
    (require (= (size defs) (size rows)) "core: incomplete POSIX interface")
    (fold (i 0 (size rows)) (k 0)
      (let ((d (at defs i)) (row (at rows i)))
        (require (and (>= (size d) 5) (= (head d) "defun")
                      (= (get d 1) (cat "lp_" (head row)))
                      (iv-same (at d 2) (at row 1)) (= (get d 3) (get row 2)))
                 (cat "core: POSIX ABI mismatch for " (head row))) 0))
    (progn0)))

(defun px-assembly ((src str)) unit
  (px-interface src)
  (hp-memory-native 0 (cat4 (hp-project-memory) "\n" (hp-project-emacs) (cat "\n" src)) true true)
  (each (read-all "dynlib_open dynlib_open_for_eln dynlib_sym dynlib_func dynlib_error dynlib_close tparam")
    (lambda ((name node)) unit
      (print (cat4 ".globl _" (tag name) "\n_" (cat3 (tag name) ":\nb _rt_lp_" (tag name))))))
  (print ".globl _dynlib_addr
_dynlib_addr:
stp x29,x30,[sp,#-16]!
mov x29,sp
sub sp,sp,#32
mov x3,sp
bl _rt_lp_dynlib_addr
mov sp,x29
ldp x29,x30,[sp],#16
ret"))
