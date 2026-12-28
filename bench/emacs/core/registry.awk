# Pinned alloc.c. Keep the real layout and forward declarations.
/^enum mem_type$/ || /^struct mem_node$/ { emit = 1 }
/^extern void \*lisp_malloc / || /^extern void lisp_free / { print }
/^static bool$/ || /^\/\* If P is a pointer into a live Lisp string/ ||
/^\/\*\*+  Allocation of aligned/ || /^#ifndef HAVE___BUILTIN_UNWIND_INIT/ { emit = 0 }
emit
/^extern struct mem_node \*mem_find / { emit = 0 }
# Extract these functions through the closing brace at column zero.
/^lp_check_link \(struct / || /^finalizer_insert \(struct / ||
/^unchain_finalizer \(struct / { print "static void"; single = 1 }
/^ADVANCE \(/ { print "static struct Lisp_Vector *"; single = 1 }
single {
  print
  if (/\{$/) depth++
  if (/^}/) {
    depth--
    if (!depth) single = 0
  }
}
