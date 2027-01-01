// Keep the call boundaries visible in the ARC frontend's output.
typedef unsigned long Word;

__attribute__((ns_returns_retained, noinline))
static id keep(id value) { return value; }

__attribute__((noinline))
static Word bits(id value) { return (Word)(__bridge void *)value; }

Word probe(id object) {
    id local = keep(object);
    return bits(local);
}

Word matches(id a, id b) {
    id value = keep(a);
    return value == b;
}

Word barrier(id a, id __weak *where) {
    id value = keep(a);
    return value == *where;
}

id __attribute__((ns_returns_retained)) give(id object) { return keep(object); }
