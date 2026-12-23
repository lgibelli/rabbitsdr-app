// Products of matrices, in tiles that fit into the registers.
#include "vectors.h"

#define HIGH_ 6                               // rows of a tile
#define VECTORS (MANY_REGISTERS ? 4 : 2)
#define WIDE (4 * VECTORS)                    // columns of a tile
#define DEEP 256                              // so that what a tile needs of b stays in the fastest memory

/// Adds k * a * b to one tile of z. A step in `a` is `down` from row to row and `on` along the sum; a step in `b` along the sum is `rb`.
INLINE void tile(const size_t rows, size_t columns, size_t deep, float k, const float *a, size_t down, size_t on, const float *b, size_t rb, float *z, size_t rz) {
    float4 sums[HIGH_][VECTORS];
    #pragma clang loop unroll(full)
    for (size_t r = 0; r < rows; r++) for (size_t v = 0; v < VECTORS; v++) sums[r][v] = 0;
    // An address for each row. The empty line of assembler keeps the compiler from working out each from the one before,
    // for which the processor would have to wait. That makes a third of the speed.
    const float *from[HIGH_];
    #pragma clang loop unroll(full)
    for (size_t r = 0; r < rows; r++) { from[r] = a + r * down; __asm__("" : "+r"(from[r])); }
    for (size_t d = 0; d < deep; d++, b += rb) {
        float4 w[VECTORS];
        #pragma clang loop unroll(full)
        for (size_t v = 0; v < VECTORS; v++) w[v] = load_f(b + 4 * v);
        #pragma clang loop unroll(full)
        for (size_t r = 0; r < rows; r++) {
            const float x = *from[r];
            from[r] += on;
            #pragma clang loop unroll(full)
            for (size_t v = 0; v < VECTORS; v++) sums[r][v] += x * w[v];
        }
    }
    for (size_t r = 0; r < rows; r++) {
        float *to = z + r * rz;
        if (columns == WIDE) for (size_t v = 0; v < VECTORS; v++) store_f(to + 4 * v, load_f(to + 4 * v) + k * sums[r][v]);
        else { float all[WIDE]; memcpy(all, sums[r], sizeof all); for (size_t c = 0; c < columns; c++) to[c] += k * all[c]; }
    }
}

static void column_of_tiles(size_t rows, size_t columns, size_t deep, float k, const float *a, size_t down, size_t on, const float *b, size_t rb, float *z, size_t rz) {
    size_t r = 0;
    for (; r + HIGH_ <= rows; r += HIGH_) tile(HIGH_, columns, deep, k, a + r * down, down, on, b, rb, z + r * rz, rz);
    a += r * down; z += r * rz;
    switch (rows - r) {
        case 1: tile(1, columns, deep, k, a, down, on, b, rb, z, rz); break;
        case 2: tile(2, columns, deep, k, a, down, on, b, rb, z, rz); break;
        case 3: tile(3, columns, deep, k, a, down, on, b, rb, z, rz); break;
        case 4: tile(4, columns, deep, k, a, down, on, b, rb, z, rz); break;
        case 5: tile(5, columns, deep, k, a, down, on, b, rb, z, rz); break;
    }
}

static void multiply_all(size_t rows, size_t columns, float m, float *z, size_t rz) {
    for (size_t r = 0; r < rows; r++) {
        float *row = z + r * rz;
        if (m == 0) memset(row, 0, columns * sizeof *row);         // whatever was there, even if it was no number
        else if (m != 1) for (size_t c = 0; c < columns; c++) row[c] *= m;
    }
}

/// z = k * a * x + m * z for one column x. The rows of `a` lie `ra` apart, the results `rz`.
static void times_column(size_t rows, size_t deep, float k, const float *a, size_t ra, const float *x, float m, float *z, size_t rz) {
    if (k == 1 && m == 0) { pk_filter(a, (ptrdiff_t)ra, 1, x, 1, z, (ptrdiff_t)rz, rows, deep); return; }
    float some[64];
    multiply_all(rows, 1, m, z, rz);
    for (size_t r = 0; r < rows; r += 64) {
        const size_t n = rows - r < 64 ? rows - r : 64;
        pk_filter(a + r * ra, (ptrdiff_t)ra, 1, x, 1, some, 1, n, deep);
        for (size_t i = 0; i < n; i++) z[(r + i) * rz] += k * some[i];
    }
}

void pk_matrix_multiply(size_t rows, size_t columns, size_t deep, float k, const float *a, size_t ra, int turn_a, const float *b, size_t rb, int turn_b, float m, float *z, size_t rz) {
    if (k != 0) {
        // One column, or few rows with what they are multiplied by already side by side.
        if (!turn_a && columns == 1 && (turn_b || rb == 1)) { times_column(rows, deep, k, a, ra, b, m, z, rz); return; }
        if (!turn_a && turn_b && rows < 4) { for (size_t r = 0; r < rows; r++) times_column(columns, deep, k, b, rb, a + r * ra, m, z + r * rz, 1); return; }
    }
    multiply_all(rows, columns, m, z, rz);
    if (k == 0 || deep == 0) return;

    const size_t down = turn_a ? 1 : ra, on = turn_a ? ra : 1;
    float side[DEEP * WIDE];
    for (size_t d = 0; d < deep; d += DEEP) {
        const size_t part = deep - d < DEEP ? deep - d : DEEP;
        for (size_t c = 0; c < columns; c += WIDE) {
            const size_t wide = columns - c < WIDE ? columns - c : WIDE;
            const float *from = turn_b ? b + c * rb + d : b + d * rb + c;
            if (!turn_b && wide == WIDE && rows <= 2 * HIGH_) {
                column_of_tiles(rows, wide, part, k, a + d * on, down, on, from, rb, z + c, rz);
                continue;
            }
            if (wide < WIDE) memset(side, 0, part * WIDE * sizeof *side);
            if (turn_b) {
                size_t w = 0;
                for (; w + 4 <= wide; w += 4) {
                    const float *p = from + w * rb, *q = p + rb, *s = q + rb, *t = s + rb;
                    size_t i = 0;
                    for (; i + 4 <= part; i += 4) {
                        const float4 x = load_f(p + i), y = load_f(q + i), u = load_f(s + i), v = load_f(t + i);
                        const float4 xy = LOW(x, y), uv = LOW(u, v), xy2 = HIGH(x, y), uv2 = HIGH(u, v);
                        float *to = side + i * WIDE + w;
                        store_f(to, __builtin_shufflevector(xy, uv, 0, 1, 4, 5)); store_f(to + WIDE, __builtin_shufflevector(xy, uv, 2, 3, 6, 7));
                        store_f(to + 2 * WIDE, __builtin_shufflevector(xy2, uv2, 0, 1, 4, 5)); store_f(to + 3 * WIDE, __builtin_shufflevector(xy2, uv2, 2, 3, 6, 7));
                    }
                    for (; i < part; i++) store_f(side + i * WIDE + w, (float4){ p[i], q[i], s[i], t[i] });
                }
                for (; w < wide; w++) for (size_t i = 0; i < part; i++) side[i * WIDE + w] = from[w * rb + i];
            } else for (size_t i = 0; i < part; i++) memcpy(side + i * WIDE, from + i * rb, wide * sizeof *side);
            column_of_tiles(rows, wide, part, k, a + d * on, down, on, side, WIDE, z + c, rz);
        }
    }
}
