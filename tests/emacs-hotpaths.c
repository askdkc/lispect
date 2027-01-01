/* Independent host model for the compiler's private Emacs bridge. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "failed at line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
typedef uintptr_t Word;
typedef struct { Word count, value; } Entry;
typedef struct { Word base, hot_bytes, bitmap, symbols, end, root; } View;
extern void lp_gc_drain(Word, Word *, Entry **, Word *, unsigned *, Word *, void (*)(Word), View *);
extern Word lp_fold_words(const unsigned char *, Word, Word, Word, Word, Word, Word *, Word);
extern Word lp_fold_stop(const unsigned char *, Word, Word, Word, Word, Word, Word *, Word);
extern Word lp_alist_prefix(Word, Word, Word, Word, Word *, Word *);

static void folds(void) {
    unsigned char polls[256] = {0};
    for (Word n = 0; n < 256; ++n) {
        Word x = (n - 23) * 913, step = -n - 1, mask = ~(n * 17);
        Word flip = 0x7777777777844, seed = n * 11, sum = seed, out;
        for (Word stop = 0; stop <= n; ++stop) {
            polls[stop] = 1;
            CHECK(lp_fold_stop(polls, n, x, step, mask, flip, &out, seed) == stop);
            CHECK(out == sum * 4 + 2);
            if (!stop || stop == n) {
                CHECK(lp_fold_words(polls, n, x, step, mask, flip, &out, seed) == stop);
                CHECK(out == sum * 4 + 2);
            }
            polls[stop] = 0;
            sum += ((x + step * stop) & mask) ^ flip;
        }
    }
    puts("32896 fold budgets and interruption points");
}

static void keymaps(void) {
    Word cells[302][4], hint[514] = {0}, head = (Word)cells + 3;
    Word bounds[] = {(Word)cells, (Word)(cells + 302)};
    for (int i = 0; i < 302; ++i) {
        cells[i][0] = (Word)&cells[i][2] + 3;
        cells[i][1] = i < 301 ? (Word)cells[i + 1] + 3 : 0;
        cells[i][2] = 4 * i + 2;
    }
    CHECK(lp_alist_prefix(head, 1, 48, 96, hint, bounds) == (Word)cells[256] + 3);
    for (int i = 0; i < 256; ++i) {
        Word result = lp_alist_prefix(head, 4 * i + 2, 48, 96, hint, bounds);
        CHECK(result == (Word)cells[i] + 3);
    }
    CHECK(lp_alist_prefix(head, 1, 48, 96, hint, bounds) == (Word)cells[256] + 3);
    CHECK(hint[0] > 0 && hint[0] <= 256);
    /* Reach the cached sequence through a longer uncached prefix. */
    Word prefix[2] = {cells[0][0], head};
    CHECK(lp_alist_prefix((Word)prefix + 3, 1, 48, 96, hint, bounds) == (Word)cells[255] + 3);
    cells[181][2] = 48;
    CHECK(lp_alist_prefix(head, 1, 48, 96, hint, bounds) == (Word)cells[181] + 3);
    cells[167][0] = (Word)&cells[181][2] + 3;
    CHECK(lp_alist_prefix(head, 1, 48, 96, hint, bounds) == (Word)cells[167] + 3);
    cells[93][1] = (Word)cells[181] + 3;
    CHECK(lp_alist_prefix(head, 1, 48, 96, hint, bounds) == (Word)cells[181] + 3);
    puts("256 keymap matches, traversal limit, changed key, pair and tail");
}

static Word symbols[12], image[128], history[512], expected[512];
static uint32_t marks[4];
static Entry first[12], second[16], *stack;
static Word depth, capacity;
static unsigned cursor, slow_calls;

/* A callback can move the whole mark stack, add a new child and mark
   a symbol that also occurs later in a pending range. */
static void slow(Word object) {
    CHECK(object == 48 && !slow_calls++ && history[cursor] == object);
    CHECK(stack == first && depth == 2 && capacity == 12);
    CHECK(first[1].count == 2 && first[1].value == (Word)&image[7]);
    symbols[6] = 1;
    cursor = (cursor + 1) & 511;
    memcpy(second, first, depth * sizeof(Entry));
    memset(first, 0, sizeof(first));
    stack = second;
    capacity = 16;
    stack[depth++] = (Entry){0, 202};
}

static void drain(void) {
    Word symbol = (Word)&image[32] - (Word)symbols;
    Word pair = (Word)&image[16] + 3, other = (Word)&image[18] + 3;
    Word *arena = NULL;
    CHECK(posix_memalign((void **)&arena, 32768, 32768) == 0);
    memset(arena, 0, 32768);
    View view = {(Word)image, sizeof(image), (Word)marks, (Word)symbols,
                 (Word)(image + 128), (Word)image + 5};
    symbols[0] = 1;
    image[0] = 8;
    image[1] = 6;
    image[2] = pair;
    image[3] = symbol;
    image[4] = other;
    image[5] = symbol;
    image[6] = 48;
    image[7] = 48;
    image[16] = 0;
    image[17] = pair;
    image[18] = symbol;
    image[19] = 34;
    image[33] = (Word)&image[40] + 4;
    image[34] = 42;
    image[35] = 50;
    image[36] = 58;
    for (unsigned start = 0; start < 512; ++start) {
        unsigned slot = (start * 131) % 2030;
        /* Include the high bit of a 64-cell mark word and the last
           partially filled word. */
        if (start == 511) slot = 2029;
        image[8] = (Word)&arena[slot * 2] + 3;
        arena[4060 + slot/64] = (Word)1 << (slot % 64);
        memset(marks, 0, sizeof(marks));
        memset(history, 0xab, sizeof(history));
        memcpy(expected, history, sizeof(history));
        symbols[6] = 0;
        depth = 1;
        capacity = 12;
        stack = first;
        stack[0] = (Entry){0, 0xabcdef};
        cursor = start;
        slow_calls = 0;
        Word order[] = {view.root, 6, pair, 0, pair, symbol, 42, 58, 50,
                        other, symbol, 34, symbol, 48, 202, 48, image[8]};
        unsigned next = start;
        for (size_t i = 0; i < sizeof(order)/sizeof(*order); i++) {
            expected[next] = order[i];
            next = (next + 1) & 511;
        }
        lp_gc_drain(depth, &depth, &stack, &capacity, &cursor, history, slow, &view);
        CHECK(cursor == next && slow_calls == 1 && !memcmp(history, expected, sizeof(history)));
        CHECK(depth == 1 && stack == second && stack[0].value == 0xabcdef);
        CHECK(marks[0] == (1u | (1u << 16) | (1u << 18)));
        CHECK(marks[1] == 257 && !marks[2] && !marks[3]);
        arena[4060 + slot/64] = 0;
    }
    free(arena);
    view.root = 10;
    depth = capacity = 0;
    stack = NULL;
    cursor = 511;
    lp_gc_drain(0, &depth, &stack, &capacity, &cursor, history, slow, &view);
    CHECK(cursor == 0 && history[511] == 10 && depth == 0 && stack == NULL);
    puts("512 GC history offsets, shared marks, self cycle, stack relocation and empty stack");
}

int main(void) {
    folds();
    keymaps();
    drain();
}
