"""CPython baseline. Apply the same 32-bit integer mix to each counter."""

import sys


def checksum(n):
    total = 0
    for i in range(n):
        x = (i * 1664525 + 1013904223) & 0xFFFFFFFF
        total += x ^ (x >> 16)
    return total


if __name__ == "__main__":
    print(checksum(int(sys.argv[1])))
