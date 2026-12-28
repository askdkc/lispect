# Pinned alloc.c. Keep the real layout and forward declarations, with
# the production no-sanitize attribute omitted from the isolated walker.
/^enum mem_type$/ || /^struct mem_node$/ { emit = 1 }
/^mem_init \(/ { print "static void"; emit = 1 }
/^lisp_malloc \(/ { print "static void *"; emit = 1 }
/^mark_memory \(/ { print "void"; emit = 1 }
/^static bool$/ || /^\/\* If P is a pointer into a live Lisp string/ ||
/^\/\*\*+  Allocation of aligned/ || /^#ifndef HAVE___BUILTIN_UNWIND_INIT/ { emit = 0 }
emit
/^static struct mem_node \*mem_find / { emit = 0 }
