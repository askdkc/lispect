#include <algorithm>
#include <cstdio>

namespace math {
template <typename T>
__attribute__((noinline)) T square(T x) {
    return x * x;
}

int bounded_square(int x) {
    return square(std::clamp(x, 2, 4));
}
}

int main(int argc, char **) {
    std::printf("square=%d\n", math::bounded_square(argc));
    return 0;
}
