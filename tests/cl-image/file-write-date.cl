;;; A fixed physical timestamp in UTC. Symlink date is the target date.
(assert (= (file-write-date "root/date.txt") 3968988800))
(assert (= (file-write-date "root/date-link.txt") 3968988800))
(assert (handler-case (progn (file-write-date "root/missing-date.txt") nil)
          (file-error () t)))
(assert (handler-case (progn (file-write-date "root/*.txt") nil)
          (file-error () t)))
t
