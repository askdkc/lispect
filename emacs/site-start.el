;;; site-start.el --- Load the Lispect editor commands for this app -*- lexical-binding: t; -*-
;; Keep the ELN tied to this bundle. Emacs -Q and --no-site-file bypass it.
(require 'replace)
(load (expand-file-name "lispect-commands.eln" (file-name-directory load-file-name))
      nil t t)
