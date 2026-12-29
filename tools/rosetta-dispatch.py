"""Share service slot order and SIMD semantics with the static translator."""
from rosetta import SERVICES, service, vector

print('static void vm_service(unsigned slot, U *x) { switch (slot) {')
for slot in range(len(SERVICES)):
    print(f'case {slot}: {service(slot)} break;')
print('default: die("unknown service"); }}')

print('static void vm_vector(unsigned w, int d, int a, int b, U *x, Vec *v) {')
for mask, ops in [
    (0xffffffe0, [0x4f000400, 0x4f000480]),
    (0xfffffc00, [0x1e260000, 0x9e660000, 0x4e080c00, 0x4e181c00, 0x5ef1b800,
                  0x4eb1b800, 0x6eb0a800, 0x6ea06800, 0x4e21d800, 0x6ea1f800,
                  0x4ea1b800, 0x4e040c00, 0x6e205800, 0x6ea0b800]),
    (0xffe0fc00, [0x4ee08400, 0x4e201c00, 0x4ea01c00, 0x6e201c00, 0x4ea08400,
                  0x6ea08400, 0x4ea09c00, 0x4ea03400, 0x4ea03c00, 0x6ea08c00,
                  0x4ea04400, 0x4ea06400, 0x4ea06c00, 0x6e601c00, 0x6f200400]),
]:
    print(f'switch (w & {mask}u) {{')
    for op in ops:
        print(f'case {op}u: {vector(op, "d", "a", "b")} return;')
    print('}')
print('die("unknown SIMD operation"); }')
