// Private numeric workspace for the Lispect lowering visitor. It is created
// from source on each call and discarded before control returns to Lisp.
// Unsupported forms and all capacity limits select the general compiler.
#include <setjmp.h>
#include <stdatomic.h>

enum { P_INT = 1, P_BOOL, P_NODE, P_STR, P_UNIT, P_LIST };
enum { P_GROUP, P_NAME, P_NUMBER, P_STRING };
enum {
    P_CALL = 1,
    P_LET,
    P_LET_STAR,
    P_IF,
    P_COND,
    P_AND,
    P_OR,
    P_PLUS,
    P_MUL,
    P_EQ,
    P_NE,
    P_FOLD,
    P_WHILE,
    P_LAMBDA,
    P_APPLY,
    P_FUNCTION,
    P_PROGN,
    P_WHEN,
    P_UNLESS,
    P_PRINT,
    P_DEFUN,
    P_RESERVED,
    P_UNSAFE,
    P_HANDLE
};
#define SERVICE_ID(n, k) S_##k,
enum {
    S_FIRST = 5,
    PRIMITIVES(SERVICE_ID) S_COUNT,
    S_add,
    S_sub,
    S_mul,
    S_eq,
    S_lt,
    S_le,
    S_gt,
    S_ge,
    S_band,
    S_bor,
    S_xor,
    S_shl,
    S_shr,
    S_not
};
#define SERVICE_NAME(n, k) [S_##k] = #k,
static const char *service_names[] = {PRIMITIVES(SERVICE_NAME)[S_add] = "add",
                                      "sub",
                                      "mul",
                                      "eq",
                                      "lt",
                                      "le",
                                      "gt",
                                      "ge",
                                      "band",
                                      "bor",
                                      "xor",
                                      "shl",
                                      "shr",
                                      "not"};
enum {
    MAX_ARGS = 32,
    MAX_BIND = 256,
    MAX_FUN = 4096,
    MAX_STRINGS = 16384,
    MAX_CODE = IMAGE_BYTES / 4
};
typedef struct {
    uint32_t end, name;
    uint16_t n, kind;
    uint32_t len;
    union {
        int64_t number;
        const char *string;
    };
} Token;
typedef struct {
    const char *p;
    uint32_t length, hash;
    uint16_t form, type, primitive, function;
    uint8_t argc, result, args[MAX_ARGS];
    bool valid;
} Symbol;
typedef struct {
    uint32_t *words;
    unsigned len, cap, offset;
} Block;
typedef struct {
    unsigned pc, target;
    bool address;
} Reloc;
typedef struct {
    unsigned start, end, name, body, owner;
    Block code;
    Reloc *fix;
    unsigned nfix, cap;
    bool ready;
} Routine;
typedef struct {
    Token *tokens;
    unsigned nt, capacity, nf, jobs, entry, nsyms;
    uint16_t index[MAX_STRINGS];
    Symbol syms[MAX_STRINGS / 2];
    Routine func[MAX_FUN];
    unsigned order[MAX_FUN];
    unsigned norder;
    char *strings;
    jmp_buf invalid;
} Module;
#define CHECK(m, c)                                                                                \
    do {                                                                                           \
        if (!(c))                                                                                  \
            longjmp((m)->invalid, 1);                                                              \
    } while (0)

static unsigned intern(Module *m, const char *s, size_t len) {
    uint32_t h = 0;
    for (size_t i = 0; i < len; ++i)
        h = (h * 33) ^ (unsigned char)s[i];
    unsigned slot = h & (MAX_STRINGS - 1);
    while (m->index[slot]) {
        unsigned id = m->index[slot];
        Symbol *sym = &m->syms[id];
        if (sym->hash == h && sym->length == len && !memcmp(sym->p, s, len))
            return id;
        slot = (slot + 1) & (MAX_STRINGS - 1);
    }
    unsigned id = ++m->nsyms;
    CHECK(m, id < MAX_STRINGS / 2);
    Symbol *sym = &m->syms[id];
    sym->p = s;
    sym->length = len;
    sym->hash = h;
    bool valid = len && ((*s >= 'a' && *s <= 'z') || *s == '_');
    for (size_t i = 1; i < len && valid; ++i)
        valid = (s[i] >= 'a' && s[i] <= 'z') || (s[i] >= '0' && s[i] <= '9') ||
                strchr("_!?-+*/<=>", s[i]);
    sym->valid = valid;
    m->index[slot] = id;
    return id;
}
#define SYM(m, s) ((m)->syms[intern(m, s, strlen(s))])
static bool delim(unsigned char c) {
    return c <= 32 || c == '(' || c == ')' || c == ';' || c == '"' || c == 39 || c == 96 || c == 44;
}

// A group immediately precedes its children. end skips the entire subtree.
static void tokenize(Module *m, const char *s, char *text) {
    unsigned open[130], depth = 0;
    if (s[0] == '#' && s[1] == '!')
        while (*s && *s != '\n')
            ++s;
    while (*s) {
        if ((unsigned char)*s <= 32) {
            ++s;
            continue;
        }
        if (*s == ';') {
            while (*s && *s != '\n')
                ++s;
            continue;
        }
        if (*s == ')') {
            CHECK(m, depth);
            m->tokens[open[--depth]].end = m->nt;
            ++s;
            continue;
        }
        CHECK(m, depth < 128 && m->nt < m->capacity);
        if (depth) {
            Token *parent = &m->tokens[open[depth - 1]];
            CHECK(m, parent->n < UINT16_MAX);
            ++parent->n;
        }
        unsigned pos = m->nt++;
        Token *t = &m->tokens[pos];
        t->end = m->nt;
        if (*s == '(') {
            open[depth++] = pos;
            ++s;
            continue;
        }
        if (*s == '"') {
            ++s;
            t->kind = P_STRING;
            t->string = text;
            while (*s != '"') {
                CHECK(m, *s);
                char c = *s++;
                if (c == '\\') {
                    c = *s++;
                    if (c == 'n')
                        c = '\n';
                    else if (c == 't')
                        c = '\t';
                    else if (c == 'r')
                        c = '\r';
                    else
                        CHECK(m, c == '\\' || c == '"');
                }
                *text++ = c;
            }
            ++s;
            t->len = text - t->string;
            continue;
        }
        CHECK(m, !delim(*s) && *s != '@');
        char *word = text;
        while (!delim(*s)) {
            unsigned char c = *s++;
            *text++ = (c >= 'A' && c <= 'Z') ? c + 32 : c;
        }
        size_t len = text - word;
        *text++ = 0;
        if (parse(word, &t->number))
            t->kind = P_NUMBER;
        else {
            t->kind = P_NAME;
            t->name = intern(m, word, len);
        }
    }
    CHECK(m, !depth);
}
static unsigned type_at(Module *m, unsigned x) {
    CHECK(m, x < m->nt);
    Token *t = m->tokens + x;
    if (t->kind == P_NAME) {
        unsigned type = m->syms[t->name].type;
        CHECK(m, type);
        return type;
    }
    CHECK(m, t->kind == P_GROUP && t->n == 3 && t[1].name == intern(m, "fn", 2) &&
                 t[2].kind == P_GROUP && t[2].n == 1);
    unsigned a = type_at(m, x + 3), r = type_at(m, t[2].end);
    CHECK(m, a < 16 && r < 16);
    return (a << 4) | r;
}
static void declarations(Module *m, const char *rules, const char *src) {
    const char *types[] = {"", "i64", "bool", "node", "str", "unit", "list"};
    for (unsigned i = 1; i <= P_LIST; ++i)
        SYM(m, types[i]).type = i;
    const char *syntax[] = {
        "",         "",      "let",  "let*",   "if",    "cond",  "and",    "or",
        "+",        "*",     "=",    "/=",     "fold",  "while", "lambda", "funcall",
        "function", "progn", "when", "unless", "print", "defun"};
    for (unsigned i = P_LET; i <= P_DEFUN; ++i)
        SYM(m, syntax[i]).form = i;
    SYM(m, "unsafe").form = P_UNSAFE;
    SYM(m, "share").form = SYM(m, "move!").form = P_HANDLE;
    const char *reserved[] = {"defmacro", "defthm",    "defkernel", "quote",   "quasiquote",
                              "unquote",  "list",      "requires",  "ensures", "emits",
                              "implies",  "invariant", "decreases", "with-borrow", "with-borrow-mut"};
    for (unsigned i = 0; i < sizeof reserved / sizeof *reserved; ++i)
        SYM(m, reserved[i]).form = P_RESERVED;
    const char *constants[] = {"true", "false", "nil", "result"};
    for (unsigned i = 0; i < 4; ++i)
        SYM(m, constants[i]).valid = false;
    m->nt = 1;
    tokenize(m, rules, m->strings);
    Token *t = m->tokens;
    for (unsigned i = 1; i < m->nt; i = t[i].end) {
        CHECK(m, !t[i].kind && t[i].n >= 3 && t[i].n <= MAX_ARGS + 3 && t[i + 1].name &&
                     t[i + 2].name);
        Symbol *sym = &m->syms[t[i + 1].name];
        const char *name = m->syms[t[i + 2].name].p;
        for (unsigned j = 6; j < sizeof service_names / sizeof *service_names; ++j)
            if (service_names[j] && !strcmp(service_names[j], name))
                sym->primitive = j;
        CHECK(m, sym->primitive && !sym->argc);
        sym->result = type_at(m, i + 3);
        for (unsigned p = t[i + 3].end; p < t[i].end; p = t[p].end)
            sym->args[sym->argc++] = type_at(m, p);
    }
    unsigned first = m->nt;
    tokenize(m, src, m->strings + strlen(rules) + 1);
    // Restrict this path to definitions followed by a single invocation.
    // Macros, contracts and theorem-bearing units keep
    // the full checked path.
    for (unsigned i = first; i < m->nt; i = t[i].end) {
        CHECK(m, !t[i].kind && t[i].n && t[i + 1].name && m->nf + 1 < MAX_FUN);
        unsigned id = ++m->nf;
        Routine *r = m->func + id;
        r->start = i;
        r->end = t[i].end;
        if (m->syms[t[i + 1].name].form != P_DEFUN) {
            CHECK(m, t[i].end == m->nt);
            m->entry = id;
            r->body = i;
            break;
        }
        CHECK(m, t[i].n >= 5 && t[i + 2].name && !t[i + 3].kind && t[i + 3].n <= MAX_ARGS);
        r->name = t[i + 2].name;
        Symbol *sym = &m->syms[r->name];
        CHECK(m, sym->valid && !sym->form && !sym->primitive && !sym->function);
        sym->function = id;
        for (unsigned p = i + 4; p < t[i + 3].end; p = t[p].end) {
            CHECK(m, !t[p].kind && t[p].n == 2 && t[p + 1].name);
            sym->args[sym->argc++] = type_at(m, p + 2);
        }
        sym->result = type_at(m, t[i + 3].end);
        r->body = t[t[i + 3].end].end;
    }
    CHECK(m, m->entry);
    m->jobs = m->nf;
    for (unsigned id = 1; id <= m->jobs; ++id) {
        Routine *r = m->func + id;
        for (unsigned p = r->body; p < r->end; ++p) {
            if (!t[p].kind && t[p].n && m->syms[t[p + 1].name].form == P_LAMBDA) {
                CHECK(m, m->nf + 1 < MAX_FUN);
                unsigned j = ++m->nf, q = m->norder++;
                t[p].number = j;
                m->func[j].owner = id;
                m->func[j].start = p;
                m->func[j].end = t[p].end;
                // A final nested lambda shares its parent's exclusive end.
                // Link the inner body first, matching the reference encoder.
                while (q && m->func[m->order[q - 1]].end >= t[p].end) {
                    m->order[q] = m->order[q - 1];
                    --q;
                }
                m->order[q] = j;
            }
        }
        m->order[m->norder++] = id;
    }
}

// A location packs the type, base register and V index. Local i64/bool
// operations access only the numeric lane. Other moves preserve both pointers.
typedef uint32_t Loc;
static inline unsigned type(Loc v) { return v >> 24; }
static inline unsigned base_reg(Loc v) { return 19 + ((v >> 20) & 3); }
static inline unsigned index_of(Loc v) { return v & 0xfffff; }
static inline Loc location(unsigned t, unsigned base, unsigned i) {
    return (t << 24) | ((base - 19) << 20) | i;
}
typedef struct {
    unsigned name;
    Loc v;
    bool shown;
} Binding;
typedef struct {
    Routine *fn;
    unsigned slots, nbind, mark, saved_pc, saved_slots, nargs, ncapture, result, arg_type;
    unsigned body_pc, tail_fix;
    Binding env[MAX_BIND];
    Loc args[512], captures[MAX_BIND];
    bool leaf;
} Frame;
typedef struct {
    Module *m;
    Frame stack[12];
    unsigned level, owner, sp, depth;
    jmp_buf failed;
    V roots[32768];
} Worker;
static _Thread_local Worker *current_worker;
static _Noreturn void decline(void) { longjmp(current_worker->failed, 1); }
#define NEED(c)                                                                                    \
    do {                                                                                           \
        if (!(c))                                                                                  \
            decline();                                                                             \
    } while (0)
static inline Loc fresh_slot(Frame *f, unsigned t) {
    NEED(f->slots < 65536 && t < 256);
    return location(t, 19, f->slots++);
}
static inline unsigned pc(Frame *f) { return f->fn->code.len; }
static inline void word(Frame *f, uint32_t ins) {
    Block *b = &f->fn->code;
    if (b->len == b->cap) {
        NEED(b->cap < MAX_CODE);
        unsigned cap = b->cap ? b->cap * 2 : 256;
        void *p = realloc(b->words, cap * sizeof(uint32_t));
        NEED(p);
        b->words = p;
        b->cap = cap;
    }
    b->words[b->len++] = ins;
}
static inline void patch(Frame *f, unsigned i, uint32_t ins) {
    NEED(i < pc(f));
    f->fn->code.words[i] = ins;
}
static inline void fixup(Frame *f, unsigned target, bool address) {
    Routine *r = f->fn;
    if (r->nfix == r->cap) {
        unsigned cap = r->cap ? 2 * r->cap : 8;
        void *p = realloc(r->fix, cap * sizeof(Reloc));
        NEED(p);
        r->fix = p;
        r->cap = cap;
    }
    r->fix[r->nfix++] = (Reloc){pc(f), target, address};
    word(f, 0);
    if (address) {
        word(f, 0);
        word(f, 0);
        word(f, 0);
    }
}
static inline void immediate(Frame *f, unsigned reg, uint64_t x) {
    word(f, 0xd2800000 | ((x & 65535) << 5) | reg);
    for (unsigned i = 1; (x >>= 16); ++i)
        if (x & 65535)
            word(f, 0xf2800000 | (i << 21) | ((x & 65535) << 5) | reg);
}
static inline void add_offset(Frame *f, unsigned rd, unsigned rn, unsigned off) {
    NEED(off < 1u << 24);
    word(f, 0x91000000 | ((off & 4095) << 10) | (rn << 5) | rd);
    if (off >= 4096)
        word(f, 0x91400000 | ((off >> 12) << 10) | (rd << 5) | rd);
}
static inline void addr(Frame *f, unsigned rd, Loc v) {
    add_offset(f, rd, base_reg(v), index_of(v) * 24);
}
static inline void mem(Frame *f, bool load, unsigned rd, Loc v) {
    unsigned off = index_of(v) * 24, base = base_reg(v);
    if (off >= 32768) {
        addr(f, 12, v);
        off = 0;
        base = 12;
    }
    word(f, (load ? 0xf9400000 : 0xf9000000) | (off << 7) | (base << 5) | rd);
}
static inline void copy_to(Frame *f, unsigned rd, Loc src) {
    addr(f, 12, src);
    word(f, 0xa9402989);
    word(f, 0xf940098b);
    word(f, 0xa9002809 | (rd << 5));
    word(f, 0xf900080b | (rd << 5));
}
static void move_value(Frame *f, Loc dst, Loc src) {
    if (type(src) <= P_BOOL) {
        mem(f, true, 9, src);
        mem(f, false, 9, dst);
    } else {
        addr(f, 0, dst);
        copy_to(f, 0, src);
    }
}
static Loc assign_slot(Frame *f, Loc dst, Loc src) {
    NEED(type(src) && (!type(dst) || type(src) == type(dst)) && base_reg(dst) == 19 &&
         index_of(dst) < f->slots);
    move_value(f, dst, src);
    return dst | (type(src) << 24);
}
static inline void service(Frame *f, unsigned id) {
    NEED(id < S_COUNT);
    word(f, 0xf94002f0 | (id << 10));
    word(f, 0xd63f0200);
}
static inline void drop_slots(Frame *f, unsigned first) {
    NEED(first <= f->slots);
    if (first == f->slots)
        return;
    add_offset(f, 0, 19, 24 * first);
    immediate(f, 1, f->slots - first);
    service(f, 2);
}
static Loc constant(Frame *f, uint64_t n, unsigned t) {
    Loc v = fresh_slot(f, t);
    immediate(f, 9, n);
    mem(f, false, 9, v);
    return v;
}
static void prologue(Frame *f, Routine *r) {
    f->fn = r;
    f->slots = f->nbind = f->mark = f->saved_pc = f->saved_slots = f->nargs = f->ncapture = 0;
    f->leaf = false;
    NEED(!pc(f));
    word(f, 0xa9bc7bfd);
    word(f, 0x910003fd);
    word(f, 0xa90153f3);
    word(f, 0xa9025bf5);
    word(f, 0xf9001bf7);
    add_offset(f, 22, 0, 0);
    add_offset(f, 20, 1, 0);
    add_offset(f, 21, 2, 0);
    add_offset(f, 23, 3, 0);
    word(f, 0);
    word(f, 0);
    service(f, 0);
    add_offset(f, 19, 0, 0);
    f->body_pc = pc(f);
    f->tail_fix = 0;
}

// The unpatched ADD pairs form a linked list. Their destination is the
// traced argument area just past the last temporary of the whole routine.
static Loc self_jump(Frame *f, const Loc *args, unsigned n) {
    f->leaf = false;
    unsigned first = f->slots;
    for (unsigned i = 0; i < n; ++i)
        assign_slot(f, fresh_slot(f, type(args[i])), args[i]);
    unsigned site = pc(f);
    word(f, f->tail_fix);
    word(f, 0);
    f->tail_fix = site;
    for (unsigned i = 0; i < n; ++i)
        move_value(f, location(type(args[i]), 20, i), location(type(args[i]), 19, first + i));
    drop_slots(f, 0);
    word(f, 0x14000000 | ((f->body_pc - pc(f)) & 0x3ffffff));
    return fresh_slot(f, f->result);
}
static void epilogue(Frame *f, Loc v) {
    NEED(type(v) == f->result && !f->nargs);
    if (f->tail_fix) {
        unsigned off = f->slots * 24;
        for (unsigned site = f->tail_fix; site;) {
            unsigned prev = f->fn->code.words[site];
            patch(f, site, 0x91000000 | ((off & 4095) << 10) | (19 << 5) | 20);
            patch(f, site + 1, 0x91400000 | ((off >> 12) << 10) | (20 << 5) | 20);
            site = prev;
        }
        f->slots += current_worker->m->syms[f->fn->name].argc;
        NEED(f->slots < 65536);
    }
    if (f->leaf && f->slots <= 256) {
        unsigned bytes = (f->slots * 24 + 15) & ~15u;
        patch(f, 9, 0xd2800009 | (bytes << 5));
        patch(f, 10, 0xcb2963ff);
        patch(f, 11, 0x910003f3);
        patch(f, 12, 0xd503201f);
        patch(f, 13, 0xd503201f);
        mem(f, true, 9, v);
        word(f, 0xa9007ec9);
        word(f, 0xf9000adf);
        word(f, 0x910003bf);
    } else {
        patch(f, 9, 0xd2800000 | (f->slots << 5));
        patch(f, 10, 0xf2a00000);
        copy_to(f, 22, v);
        add_offset(f, 0, 19, 0);
        service(f, 1);
    }
    word(f, 0xf9401bf7);
    word(f, 0xa9425bf5);
    word(f, 0xa94153f3);
    word(f, 0xa8c47bfd);
    word(f, 0xd65f03c0);
    f->fn->ready = true;
}
static void primitive(Frame *f, unsigned op, Loc dst, const Loc *args, unsigned n) {
    static const uint32_t alu[] = {
        [S_add] = 0x8b0a0129, 0xcb0a0129, 0x9b0a7d29, 1,          10,         12,        13, 11,
        0x8a0a0129,           0xaa0a0129, 0xca0a0129, 0x9aca2129, 0x9aca2929, 0xd2400129};
    if (op >= S_add) {
        NEED(op <= S_not && n == (op == S_not ? 1 : 2));
        uint32_t ins = alu[op];
        mem(f, true, 9, args[0]);
        if (n == 2)
            mem(f, true, 10, args[1]);
        if (ins < 16) {
            word(f, 0xeb0a013f);
            word(f, 0x9a9f07e9 | (ins << 12));
        } else
            word(f, ins);
        mem(f, false, 9, dst);
    } else {
        NEED(op >= 6 && op < S_COUNT && n <= 5);
        if (op != S_root20)
            f->leaf = false;
        addr(f, 0, dst);
        for (unsigned i = 0; i < n; i++)
            addr(f, i + 1, args[i]);
        service(f, op);
    }
}
static Loc binary(Frame *f, unsigned op, Loc a, Loc b) {
    Loc args[2] = {a, b};
    bool eq = op == S_eq;
    if (eq) {
        NEED(type(a) == type(b) && (type(a) == P_BOOL || type(a) == P_INT || type(a) == P_STR));
        if (type(a) == P_STR)
            op = S_streq;
    } else
        NEED(type(a) == P_INT && type(b) == P_INT);
    Loc d = fresh_slot(f, eq ? P_BOOL : P_INT);
    primitive(f, op, d, args, 2);
    return d;
}
static Loc call(Frame *f, unsigned target, Loc closure_value, const Loc *args, unsigned n,
                unsigned result, bool capture) {
    f->leaf = false;
    Loc dst = fresh_slot(f, result);
    unsigned bytes = (24 * n + 15) & ~15u;
    if (bytes) {
        immediate(f, 9, bytes);
        word(f, 0xcb2963ff);
        for (unsigned i = 0; i < n; ++i) {
            add_offset(f, 0, 31, i * 24);
            copy_to(f, 0, args[i]);
        }
    }
    add_offset(f, 1, 31, 0);
    addr(f, 0, dst);
    if (capture) {
        immediate(f, 2, n);
        fixup(f, target, true);
        service(f, 3);
    } else if (closure_value) {
        addr(f, 12, closure_value);
        word(f, 0xf9400589);
        word(f, 0xf9402922);
        word(f, 0xf9402d30);
        add_offset(f, 3, 23, 0);
        word(f, 0xd63f0200);
    } else {
        immediate(f, 2, 0);
        add_offset(f, 3, 23, 0);
        fixup(f, target, false);
    }
    if (bytes) {
        immediate(f, 9, bytes);
        word(f, 0x8b2963ff);
    }
    return dst;
}

static inline unsigned child(Module *m, unsigned x, unsigned i) {
    Token *t = m->tokens;
    NEED(x < m->nt && !t[x].kind && i <= t[x].n);
    unsigned p = x + 1;
    for (unsigned k = 0; k < i; ++k)
        p = t[p].end;
    return p;
}
static inline bool named(Module *m, unsigned i, const char *name) {
    return i < m->nt && m->tokens[i].name && !strcmp(m->syms[m->tokens[i].name].p, name);
}
static void bind_slot(Module *m, Frame *f, unsigned id, Loc v, bool visible) {
    NEED(id && id <= m->nsyms && m->syms[id].valid && f->nbind < MAX_BIND);
    for (unsigned j = f->mark; j < f->nbind; ++j)
        NEED(f->env[j].name != id || (!visible && f->env[j].shown));
    f->env[f->nbind++] = (Binding){id, v, visible};
}
static Loc atom(Module *m, Frame *f, unsigned x) {
    Token *t = m->tokens + x;
    if (t->kind == P_NUMBER)
        return constant(f, t->number, P_INT);
    if (t->kind == P_STRING) {
        f->leaf = false;
        Loc dst = fresh_slot(f, P_STR);
        unsigned count = t->len / 4 + 1;
        addr(f, 0, dst);
        word(f, 0x10000069);
        word(f, 0xf9000809);
        word(f, 0x14000001 + count);
        for (unsigned j = 0; j < count; ++j) {
            uint32_t u = 0;
            size_t z = t->len - 4 * j;
            memcpy(&u, t->string + 4 * j, z >= 4 ? 4 : z);
            word(f, u);
        }
        return dst;
    }
    if (!t->kind && !t->n) {
        f->leaf = false;
        return constant(f, 0, P_LIST);
    }
    NEED(t->name);
    for (unsigned j = f->nbind; j > 0; --j)
        if (f->env[j - 1].shown && f->env[j - 1].name == t->name)
            return f->env[j - 1].v;
    if (named(m, x, "true"))
        return constant(f, 1, P_BOOL);
    if (named(m, x, "false"))
        return constant(f, 0, P_BOOL);
    if (named(m, x, "nil")) {
        f->leaf = false;
        return constant(f, 0, P_LIST);
    }
    decline();
}
static Loc apply_call(Module *m, Frame *f, unsigned x, Loc fn, bool tail) {
    Token *t = m->tokens + x;
    NEED(!t->kind && t->n);
    unsigned n = t->n - (fn ? 2 : 1);
    NEED(n <= f->nargs && n <= MAX_ARGS);
    f->nargs -= n;
    Loc *a = f->args + f->nargs;
    if (fn) {
        NEED(n == 1 && type(fn) > 16 && type(a[0]) == (type(fn) >> 4));
        return call(f, 0, fn, a, n, type(fn) & 15, false);
    }
    Symbol *s = &m->syms[t[1].name];
    NEED(s->argc == n && (s->function || s->primitive));
    for (unsigned j = 0; j < n; ++j)
        NEED(type(a[j]) == s->args[j]);
    if (tail && s->function && m->func + s->function == f->fn)
        return self_jump(f, a, n);
    if (s->function)
        return call(f, s->function, 0, a, n, s->result, false);
    Loc dst = fresh_slot(f, s->result);
    primitive(f, s->primitive, dst, a, n);
    return dst;
}
static unsigned start_lambda(Worker *w, Frame *parent, unsigned x) {
    Module *m = w->m;
    Token *t = m->tokens;
    NEED(!t[x].kind && t[x].n >= 4 && !t[x + 2].kind && t[x + 2].n == 1);
    uint64_t id = t[x].number;
    NEED(id > m->jobs && id <= m->nf && m->func[id].owner == w->owner && m->func[id].start == x &&
         w->level < 11);
    Frame *f = w->stack + ++w->level;
    prologue(f, m->func + id);
    for (unsigned j = 0; j < parent->nbind; ++j) {
        Binding b = parent->env[j];
        if (!b.shown)
            continue;
        for (unsigned p = x; p < t[x].end; ++p)
            if (t[p].name == b.name) {
                f->env[f->nbind++] = (Binding){b.name, location(type(b.v), 21, f->ncapture), true};
                f->captures[f->ncapture++] = b.v;
                break;
            }
    }
    unsigned pair = x + 3;
    NEED(!t[pair].kind && t[pair].n == 2 && t[pair + 2].name && t[t[pair].end].name);
    f->arg_type = m->syms[t[pair + 2].name].type;
    f->result = m->syms[t[t[pair].end].name].type;
    NEED(f->arg_type && f->result);
    f->mark = f->nbind;
    bind_slot(m, f, t[pair + 1].name, location(f->arg_type, 20, 0), true);
    return t[pair].end + 1;
}

// Only read-only, total terms may disappear with a while annotation.
static void observer(Module *m, unsigned x) {
    Token *t = m->tokens;
    NEED(!t[x].kind && t[x].n == 2);
    for (unsigned p = x + 2; p < t[x].end; ++p)
        if (!t[p].kind) {
            NEED(t[p].n);
            Symbol *op = &m->syms[t[p + 1].name];
            unsigned k = op->form, r = op->primitive;
            NEED(k == P_IF || (k >= P_AND && k <= P_NE) || r >= S_add || r == S_tag ||
                 r == S_numeric || r == S_integer || r == S_bytes || r == S_size || r == S_root20 ||
                 r == S_length || r == S_endp);
        }
}
// Private operations selected by pack-expr and its helpers in packed.lisp.
// 0..7: classify/navigate a token, materialize an atom, stage and apply arguments.
// 9..15: mark and clear roots, branch holes, reserve, assign, else and join.
// 16..20: bind and expose locals, restore scope and check final cond clause.
// 21..25: loop header, increment, annotations, current PC and back edge.
// 26..29: +, *, =, /=. 30..32: closure entry, return and named reference.
// 33..36: print, body start, erase checked annotations and unary minus.
// 37: apply a direct call in tail position.
static uint32_t step(Worker *w, unsigned op, unsigned x, unsigned y) {
    Module *m = w->m;
    Frame *f = w->stack + w->level;
    Token *t = m->tokens;
    if (op <= 4 || op == 6 || op == 17 || op == 20 || op == 23 || op == 30 || op == 32 ||
        op == 34 || op == 37)
        NEED(x && x < m->nt);
    switch (op) {
    case 0: {
        if (t[x].kind || !t[x].n)
            return 0;
        NEED(t[x + 1].name);
        unsigned k = m->syms[t[x + 1].name].form;
        if (k == P_HANDLE) {
            NEED(t[x].n == 2);
            f->leaf = false;
            return 22; // Erased after the general ownership and type checks.
        }
        if (k == P_UNSAFE) {
            NEED(t[x].n == 2 && !t[x + 2].kind && t[x + 2].n && t[x + 3].name);
            unsigned id = m->syms[t[x + 3].name].primitive;
            NEED(id == S_run || id == S_build || id == S_assemble || id == S_step);
            f->leaf = false;
            return 22;
        }
        unsigned id = m->syms[t[x + 1].name].primitive;
        if (id == S_run || id == S_build || id == S_assemble || id == S_step)
            NEED(x >= 3 && !t[x - 2].kind && t[x - 2].n == 2 && t[x - 2].end == t[x].end &&
                 m->syms[t[x - 1].name].form == P_UNSAFE);
        if (k == P_COND || k >= P_FOLD || ((k == P_LET || k == P_LET_STAR) && t[x].n != 3))
            f->leaf = false;
        if (k == 0) {
            if (m->syms[t[x + 1].name].primitive == S_sub && t[x].n == 2)
                return 21;
            return P_CALL;
        }
        NEED(k <= P_PRINT);
        if (k == P_COND)
            NEED(t[x].n >= 2);
        if (k == P_LET || k == P_LET_STAR || k == P_WHEN || k == P_UNLESS || k == P_APPLY)
            NEED(t[x].n >= 3);
        if (k == P_FOLD)
            NEED(t[x].n >= 4);
        return k;
    }
    case 1:
        return child(m, x, y);
    case 2:
        return t[x].end;
    case 3:
        NEED(!t[x].kind);
        return t[x].n;
    case 4:
        return atom(m, f, x);
    case 5:
        NEED(f->nargs < 512);
        f->args[f->nargs++] = x;
        return 0;
    case 6:
    case 37:
        return apply_call(m, f, x, y, op == 37);
    case 7:
        return constant(f, x, y);
    case 9:
        return f->slots;
    case 10:
        drop_slots(f, x);
        return 0;
    case 11:
        NEED(type(x) == P_BOOL);
        mem(f, true, 9, x);
        word(f, y ? 0xb4000049 : 0xb5000049);
        word(f, 0);
        return pc(f) - 1;
    case 12:
        return fresh_slot(f, 0);
    case 13:
        return assign_slot(f, x, y);
    case 14:
        word(f, 0);
        patch(f, x, 0x14000000 + pc(f) - x);
        return pc(f) - 1;
    case 15:
        patch(f, x, 0x14000000 + pc(f) - x);
        return 0;
    case 16: {
        unsigned saved = (f->mark << 16) | f->nbind;
        f->mark = f->nbind;
        return saved;
    }
    case 17:
        bind_slot(m, f, t[x].name, y, false);
        return 0;
    case 18:
        for (unsigned j = f->mark; j < f->nbind; ++j)
            f->env[j].shown = true;
        return 0;
    case 19:
        NEED((x & 65535) <= f->nbind && (x >> 16) <= (x & 65535));
        f->nbind = x & 65535;
        f->mark = x >> 16;
        return 0;
    case 20:
        NEED(named(m, x + 1, "else"));
        return 0;
    case 21:
        NEED(type(x) == P_INT && type(y) == P_INT && index_of(x) < 1366 && index_of(y) < 1366);
        mem(f, true, 9, x);
        mem(f, true, 10, y);
        word(f, 0xeb0a013f);
        word(f, 0x5400004b);
        word(f, 0);
        return pc(f) - 1;
    case 22: {
        NEED(y >= 4 && y < pc(f));
        mem(f, true, 9, x);
        word(f, 0x91000529);
        mem(f, false, 9, x);
        // Both comparison loads above fit their single-instruction form.
        word(f, 0x14000000 | ((y - 4 - pc(f)) & 0x3ffffff));
        patch(f, y, 0x14000000 + pc(f) - y);
        return 0;
    }
    case 23: {
        NEED(!t[x].kind && t[x].n >= 3);
        unsigned inv = child(m, x, 2);
        if (t[inv].kind || !t[inv].n || !named(m, inv + 1, "invariant"))
            return inv;
        NEED(t[x].n >= 5);
        unsigned rank = t[inv].end;
        NEED(named(m, rank + 1, "decreases"));
        observer(m, inv);
        observer(m, rank);
        f->saved_pc = pc(f);
        f->saved_slots = f->slots;
        return 0;
    }
    case 24:
        return pc(f);
    case 25:
        word(f, 0x14000000 | ((x - pc(f)) & 0x3ffffff));
        patch(f, y, 0x14000000 + pc(f) - y);
        return 0;
    case 36:
        return binary(f, S_sub, x, y);
    case 26:
        return binary(f, S_add, x, y);
    case 27:
        return binary(f, S_mul, x, y);
    case 28:
        return binary(f, S_eq, x, y);
    case 29: {
        Loc v = binary(f, S_eq, x, y);
        primitive(f, S_not, v, &v, 1);
        return v;
    }
    case 30:
        return start_lambda(w, f, x);
    case 31: {
        NEED(w->level);
        epilogue(f, x);
        return call(&w->stack[--w->level], f->fn - m->func, 0, f->captures, f->ncapture,
                    (f->arg_type << 4) | f->result, true);
    }
    case 32: {
        NEED(!t[x].kind && t[x].n == 2);
        Symbol *s = &m->syms[t[x + 2].name];
        NEED(s->function && s->argc == 1 && s->args[0] < 16 && s->result < 16);
        return call(f, s->function, 0, NULL, 0, (s->args[0] << 4) | s->result, true);
    }
    case 33: {
        const unsigned out[] = {0,       S_showint,  S_showbool, S_shownode,
                                S_print, S_showunit, S_showlist};
        Loc v = fresh_slot(f, P_UNIT);
        NEED(type(x));
        primitive(f, type(x) > 6 ? S_showfn : out[type(x)], v, &x, 1);
        return v;
    }
    case 34:
        return f->fn->body;
    case 35:
        NEED(type(x) == P_BOOL && type(y) == P_INT && f->saved_pc >= 14 && f->saved_pc <= pc(f) &&
             f->saved_slots <= f->slots);
        f->fn->code.len = f->saved_pc;
        f->slots = f->saved_slots;
        return 0;
    default:
        decline();
    }
}

// The callback is native Lispect, using a worker-local frame stack. Only
// numeric code, control flow and workspace operations may run on these
// threads. An attempt to allocate a managed value selects the serial path.
static V *packed_enter(size_t n) {
    Worker *w = current_worker;
    NEED(++w->depth <= 256 && n <= 32768 - w->sp);
    V *slots = w->roots + w->sp;
    w->sp += n;
    return slots;
}
static void packed_leave(V *s) {
    Worker *w = current_worker;
    w->sp = s - w->roots;
    --w->depth;
}
static void packed_clear(V *s, size_t n) {
    (void)s;
    (void)n;
}
static void packed_step(V *out, V *op, V *x, V *y) {
    *out = num(step(current_worker, op->n, x->n, y->n));
}
typedef struct {
    Module *m;
    Function visit;
    Service ops[S_COUNT];
    atomic_uint next;
    atomic_uint failed;
} Job;

static void compile_routine(Job *job, unsigned id) {
    Worker *w = current_worker;
    Module *m = w->m;
    Routine *r = m->func + id;
    Token *t = m->tokens;
    Frame *f = w->stack;
    w->owner = id;
    w->level = w->sp = w->depth = 0;
    prologue(f, r);
    if (id != m->entry) {
        Symbol *sym = m->syms + r->name;
        f->result = sym->result;
        f->leaf = f->result <= P_BOOL;
        unsigned p = r->start + 4;
        for (unsigned j = 0; j < sym->argc; ++j, p = t[p].end) {
            if (sym->args[j] > P_BOOL)
                f->leaf = false;
            bind_slot(m, f, t[p + 1].name, location(sym->args[j], 20, j), true);
        }
    } else
        f->result = P_UNIT;
    V arg = num(r->start), out = num(0);
    job->visit(&out, &arg, NULL, job->ops);
    NEED(!w->level && !w->depth);
    Loc v = out.n;
    if (id == m->entry) {
        drop_slots(f, 0);
        v = constant(f, 0, P_UNIT);
    }
    epilogue(f, v);
}
static void lower_group(void *opaque, size_t group) {
    (void)group;
    Job *job = opaque;
    Worker *w = calloc(1, sizeof *w);
    if (!w) {
        atomic_store(&job->failed, 1);
        return;
    }
    current_worker = w;
    w->m = job->m;
    if (setjmp(w->failed)) {
        atomic_store(&job->failed, w->owner);
    } else {
        while (!atomic_load(&job->failed)) {
            unsigned id = atomic_fetch_add(&job->next, 1);
            if (id > job->m->jobs)
                break;
            compile_routine(job, id);
        }
    }
    current_worker = NULL;
    free(w);
}
static bool link_blocks(Module *m, uint32_t *out, size_t *length) {
    unsigned n = 1;
    for (unsigned i = 0; i < m->norder; ++i) {
        Routine *r = &m->func[m->order[i]];
        if (!r->ready || r->code.len > MAX_CODE - n)
            return false;
        r->code.offset = n;
        n += r->code.len;
    }
    out[0] = 0x14000000u | m->func[m->entry].code.offset;
    for (unsigned i = 0; i < m->norder; ++i) {
        Routine *r = &m->func[m->order[i]];
        unsigned base = r->code.offset;
        memcpy(out + base, r->code.words, 4 * r->code.len);
        for (unsigned k = 0; k < r->nfix; ++k) {
            Reloc fix = r->fix[k];
            if (!fix.target || fix.target > m->nf || fix.pc + (fix.address ? 4 : 1) > r->code.len)
                return false;
            int delta = (int)m->func[fix.target].code.offset - (int)(base + fix.pc);
            uint32_t *p = out + base + fix.pc;
            if (!fix.address)
                *p = 0x94000000u | (delta & 0x3ffffff);
            else {
                unsigned dist = 4 * abs(delta);
                p[0] = 0x10000003;
                p[1] = 0xd2800009 | ((dist & 65535) << 5);
                p[2] = 0xf2a00009 | ((dist >> 16) << 5);
                p[3] = delta < 0 ? 0xcb090063 : 0x8b090063;
            }
        }
    }
    *length = n;
    return true;
}

static bool lower_module(Module *m, const char *src, const char *rules, Function visitor,
                         const char *dest) {
    if (setjmp(m->invalid))
        return false;
    size_t len = strlen(src) + strlen(rules) + 4;
    if (len > 1024 * 1024)
        return false;
    m->capacity = len / 2 + 1024;
    m->tokens = calloc(m->capacity, sizeof(Token));
    m->strings = malloc(len);
    CHECK(m, m->tokens && m->strings);
    declarations(m, rules, src);
    Job job = {.m = m, .visit = visitor, .next = 1};
    for (int i = 0; i < S_COUNT; ++i)
        job.ops[i] = decline;
    job.ops[0] = (Service)packed_enter;
    job.ops[1] = (Service)packed_leave;
    job.ops[2] = (Service)packed_clear;
    job.ops[S_step] = (Service)packed_step;
    if (m->jobs < 16)
        lower_group(&job, 0);
    else
        dispatch_apply_f(8, DISPATCH_APPLY_AUTO, &job, lower_group);
    unsigned failure = atomic_load(&job.failed);
    if (failure) {
        if (getenv("LISPECT_TRACE_ARM64"))
            fprintf(stderr, "declined function %u\n", failure);
        return false;
    }
    size_t count = 0;
    uint32_t *words = malloc(IMAGE_BYTES);
    if (!words)
        return false;
    bool ok = link_blocks(m, words, &count);
    if (ok) {
        char tmp[PATH_MAX], image[PATH_MAX];
        if (snprintf(tmp, sizeof tmp, "%s.tmp.XXXXXX", dest) >= (int)sizeof(tmp) - 8 ||
            !mkdtemp(tmp))
            die("cannot stage ARM64 output");
        snprintf(image, sizeof image, "%s/app", tmp);
        ok = write_program(words, count, image) && !rename(image, dest);
        if (!ok)
            unlink(image);
        rmdir(tmp);
        if (!ok)
            die("native build failed");
    }
    free(words);
    return ok;
}
static V p_assemble(V src, V path, V dest, V rules, V visitor) {
    struct stat a, b;
    if (!stat(str(path), &a) && !stat(str(dest), &b) && a.st_dev == b.st_dev &&
        a.st_ino == b.st_ino)
        die("output would overwrite source");
    if (!visitor.o || visitor.o->len || !visitor.o->code)
        return num(0);
    Module *m = calloc(1, sizeof *m);
    if (!m)
        return num(0);
    bool ok = lower_module(m, str(src), str(rules), (Function)visitor.o->code, str(dest));
    if (getenv("LISPECT_TRACE_ARM64"))
        fprintf(stderr, "arm64: %s (%u definitions)\n", ok ? "packed" : "general", m->jobs);
    for (unsigned i = 1; i <= m->nf; ++i) {
        free(m->func[i].fix);
        free(m->func[i].code.words);
    }
    free(m->tokens);
    free(m->strings);
    free(m);
    return num(ok);
}
