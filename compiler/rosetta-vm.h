// Runtime for compiler/rosetta.lisp. Each instruction keeps its ARM word
// index so branches, closure entries and embedded literals need no rebasing.
#define LISPECT_ROSETTA_VM
#include "rosetta.h"

typedef struct {
    unsigned char op, d, a, b;
    uint32_t word;
    U value;
} Instruction;

static unsigned char *file_data;
static size_t file_size, word_count;
static const uint32_t *words;
static Instruction *code;
static bool running;

// Generated from the same service and SIMD lowering as the static backend.
#include "rosetta-dispatch.inc"

static bool test_cc(int cc, I left, I right) {
    switch (cc) {
    case 0: return left == right;
    case 1: return left != right;
    case 10: return left >= right;
    case 11: return left < right;
    case 12: return left > right;
    case 13: return left <= right;
    default: die("unsupported condition");
    }
}

typedef struct {
    U x[32], pc;
    I left, right;
    Vec *vectors;
    V *stack;
    Pair saved;
} Frame;

static void check_target(U pc, bool function) {
    if (pc >= word_count || !code[pc].op || (function && code[pc].op != 1))
        die("invalid program target");
}

static void execute_image(U entry_pc, U end) {
    check_target(entry_pc, true);
    for (size_t pc = 1; pc < end; ++pc) {
        Instruction ins = code[pc];
        if (ins.op == 9 || ins.op == 14) check_target(ins.value, true);
        if (ins.op >= 10 && ins.op <= 12) check_target(ins.value, false);
    }
    // Keep guest calls off the Windows C stack. An extra frame is needed
    // for the enter service to report a depth error.
    Frame *frames = calloc(1026, sizeof(Frame));
    if (!frames) die("out of memory");
    Frame *f = frames;
    V result = num(0);
    f->x[0] = (U)&result;
    f->pc = entry_pc;
    args++;
    nargs--;
    running = true;
    for (;;) {
        if (f->pc >= end) die("missing return");
        Instruction ins = code[f->pc++];
        U *x = f->x, k = ins.value;
        unsigned d = ins.d, a = ins.a, b = ins.b, w = ins.word;
        x[31] = 0;
        U lhs = x[a], rhs = x[b];
        switch (ins.op) {
        case 1: case 2: break;
        case 3: {
            Pair ret = {x[0], x[1]};
            free(f->stack);
            free(f->vectors);
            if (f == frames) {
                free(frames);
                args--;
                nargs++;
                running = false;
                return;
            }
            --f;
            f->x[0] = ret.lo;
            f->x[1] = ret.hi;
            break;
        }
        case 4: f->saved = (Pair){x[0], x[1]}; break;
        case 5: x[0] = f->saved.lo; x[1] = f->saved.hi; break;
        case 6:
            if (f->stack) die("nested argument stack");
            f->stack = calloc(1, k ? k : 1);
            if (!f->stack) die("out of memory");
            break;
        case 7: store64(x[0]+16, (U)(words + f->pc + 2)); f->pc = k; break;
        case 8: x[2] = (U)(words + f->pc + 1); f->pc = k; break;
        case 9: x[3] = k; f->pc += 3; break;
        case 10: f->pc = k; break;
        case 11: if (test_cc(w & 15, f->left, f->right)) f->pc = k; break;
        case 12:
            if (((w >> 31 ? x[d] : (uint32_t)x[d]) != 0) == ((w >> 24) & 1))
                f->pc = k;
            break;
        case 13: vm_service(k, x); ++f->pc; break;
        case 14: case 15:
            if (ins.op == 15) k = x[16];
            check_target(k, true);
            if (f == frames + 1025) die("E_LIMIT: call depth exceeded");
            ++f;
            memset(f, 0, sizeof *f);
            memcpy(f->x, x, 4 * sizeof(U));
            f->pc = k;
            break;
        case 16: store64(lhs+k, x[d]); break;
        case 17: x[d] = load64(lhs+k); break;
        case 18:
            store64(lhs+k, x[d]);
            store64(lhs+k+8, x[(w >> 10) & 31]);
            break;
        case 19:
            x[d] = load64(lhs+k);
            x[(w >> 10) & 31] = load64(lhs+k+8);
            break;
        case 20: f->left = (I)lhs; f->right = (I)rhs; break;
        case 21: f->left = (I)--x[3]; f->right = 0; break;
        case 22: x[d] = k; break;
        case 23: x[d] = (x[d] & ~(65535ULL << (((w >> 21) & 3) * 16))) | k; break;
        case 24: x[d] = (a == 31 ? (U)f->stack : lhs) + k; break;
        case 25: x[d] = x[k] + lhs * rhs; break;
        case 26: x[d] = x[k] - lhs * rhs; break;
        case 27: x[d] = test_cc(k, f->left, f->right); break;
        case 28: x[d] = test_cc(k, f->left, f->right) ? lhs : rhs; break;
        case 29: x[d] = lhs >> k; break;
        case 30: x[d] = lhs & k; break;
        case 31: x[d] = lhs ^ k; break;
        case 32: x[d] = sdiv64(lhs, rhs); break;
        case 33: x[d] = lhs << (rhs & 63); break;
        case 34: x[d] = (I)lhs >> (rhs & 63); break;
        case 35: x[d] = lhs + (rhs << k); break;
        case 36: x[d] = lhs - (rhs << k); break;
        case 37: x[d] = lhs & (rhs << k); break;
        case 38: x[d] = lhs | (rhs << k); break;
        case 39: x[d] = lhs ^ (rhs << k); break;
        case 40: free(f->stack); f->stack = NULL; break;
        case 41:
            if (!f->vectors) f->vectors = calloc(32, sizeof(Vec));
            if (!f->vectors) die("out of memory");
            vm_vector(w, d, a, b, x, f->vectors);
            break;
        case 42: x[d] = lhs | k; break;
        case 43: x[d] = lhs << k; break;
        default: die("invalid instruction boundary");
        }
    }
}

static V p_step(V op, V arg1, V arg2) {
    U a = arg1.n, b = arg2.n;
    if (running) die("native-step outside lowering");
    switch (op.n) {
    case 0: {
        FILE *file = fopen(args[0], "rb");
        if (!file || fseek(file, 0, SEEK_END)) die("cannot open ARM64 image");
        long n = ftell(file);
        if (n <= 0 || n > 64*1024*1024 || fseek(file, 0, SEEK_SET)) die("invalid image size");
        file_size = n;
        file_data = malloc(file_size);
        if (!file_data || fread(file_data, 1, file_size, file) != file_size) die("cannot read image");
        fclose(file);
        return num(n);
    }
    case -1: {
        uint32_t word;
        if (file_size < 4 || a > file_size - 4) die("invalid word offset");
        memcpy(&word, file_data+a, 4);
        return num(word);
    }
    case -2:
        if (a >= file_size) die("invalid byte offset");
        return num(file_data[a]);
    case -3:
        if (words || (a & 3) || a >= file_size || b > file_size-a) die("invalid section");
        words = (const uint32_t *)(file_data+a);
        word_count = b/4;
        return num(word_count);
    case -4:
        if (!words) die("missing __TEXT,__lispect");
        return num(word_count);
    case -5:
        if (a >= word_count) die("invalid word index");
        return num(words[a]);
    case -6:
        while (a && !words[a-1]) --a;
        if (a < 2) die("empty program");
        word_count = a;
        code = calloc(a, sizeof *code);
        if (!code) die("out of memory");
        return num(a);
    case -7:
        execute_image(a, b);
        free(code);
        free(file_data);
        return num(0);
    default: {
        if (a >= word_count || op.n < 1 || op.n > 43) die("invalid instruction");
        uint32_t w = words[a];
        code[a] = (Instruction){op.n, w & 31, (w >> 5) & 31, (w >> 16) & 31, w, b};
        return num(0);
    }
    }
}
