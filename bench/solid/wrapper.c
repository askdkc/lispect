// One translation unit per job count. Call the unmodified emitted function
// directly, keeping startup and command line parsing out of the samples.
#define main PROGRAM_MAIN
#include SOURCE
#undef main
int64_t ENTRY(int64_t bits, int64_t radius, int64_t bore) {
    V params[] = {num(bits), num(radius), num(bore)};
    V answer = f0(num(0), params);
    if (top || depth || heap) die("unexpected live frame or allocation");
    return answer.n;
}
