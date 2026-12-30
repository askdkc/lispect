(defun lp_dynlib_open ((path link)) foreign-result
  (host_dlopen path (logior 1 8)))
(defun lp_dynlib_open_for_eln ((path link)) foreign-result
  (host_dlopen path 1))
(defun lp_dynlib_sym ((h link) (sym link)) foreign-result
  (host_dlsym h sym))
(defun lp_dynlib_func ((h link) (sym link)) foreign-result
  (host_dlfunc h sym))
(defun lp_dynlib_error () foreign-result
  (host_dlerror))
(defun lp_dynlib_close ((h link)) i64
  (if (= (host_dlclose h) 0) 1 0))
(defun lp_dynlib_addr ((fn link) (path (borrow-mut 8)) (sym (borrow-mut 8))
                          (info (borrow-mut 32))) i64
  (lp_mem_write path 8 0 0)
  (lp_mem_write sym 8 0 0)
  (when (/= (host_dladdr fn info) 0)
    (let* ((file (lp_mem_read info 32 0)) (name (lp_mem_read info 32 16)))
      (when (and (/= file 0) (/= name 0))
        (lp_mem_write path 8 0 file)
        (lp_mem_write sym 8 0 name))))
  0)
(defun lp_tparam ((string link) (outstring link) (len i64)
                   (arg1 i64) (arg2 i64) (arg3 i64) (arg4 i64)) owned
  (when (or (/= outstring 0) (/= (logand len 4294967295) 0)) (host_emacs_abort))
  (lp_xstrdup (host_tparm string arg1 arg2 arg3 arg4)))
