; Standalone mark-stack harness, without the Emacs host translation unit.
declare void @lp_host_invalid()
declare void @lp_host_skip(ptr)
declare void @lp_host_visit(ptr)
declare void @memory_full(i64)
declare ptr @xrealloc(ptr, i64)
