#include <stdint.h>

namespace stats {
    template<typename T>
    T square(T value) { return value * value; }

    long sum(const int *data, int n) {
        long total = 0;
        for (int i = 0; i < n; ++i)
            total += square((long)data[i]);
        return total;
    }
}

extern "C" long sum_of_squares(const int *values, int n) {
    return stats::sum(values, n);
}

int main() {
    int values[3];
    values[0] = -3;
    values[1] = 4;
    values[2] = 5;
    return sum_of_squares(values, 3) == 50 ? 0 : 1;
}
