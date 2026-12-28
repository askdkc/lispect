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
# Extract these functions through the closing brace at column zero.
/^lp_storage_valid \(/ { print "static struct mem_node *"; single = 1 }
/^lp_storage_release \(void / { print "static void"; single = 1 }
/^hash_table_free_bytes \(void / { print "static void"; single = 1 }
/^hash_table_alloc_bytes \(/ { print "static void *"; single = 1 }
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
