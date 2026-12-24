(defparameter *package-object* '#.(find-package "COMMON-LISP"))
(defparameter *package-aliases* '#(#1=#.(find-package "COMMON-LISP") #1#))
(defpackage :fasl-local-object (:use :cl))
(defparameter *local-package-object* '#.(find-package "FASL-LOCAL-OBJECT"))
