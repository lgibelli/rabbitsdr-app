// One result for each value.
#include "vectors.h"

/// The result may lie on the input, but only exactly, so every value can be worked on by itself.
#define SIDE_BY_SIDE _Pragma("clang loop vectorize(assume_safety)")

#define LOOP(ONE_AFTER_THE_OTHER, SIMPLE, STRIDED) \
    if (ONE_AFTER_THE_OTHER) { SIDE_BY_SIDE for (size_t i = 0; i < n; i++) { SIMPLE; } } \
    else for (ptrdiff_t i = 0; i < (ptrdiff_t)n; i++) { STRIDED; }

#define ONE(NAME, F) void pk_##NAME(const float *a, ptrdiff_t ia, float *z, ptrdiff_t iz, size_t n) { \
    LOOP(ia == 1 && iz == 1, z[i] = F(a[i]), z[i * iz] = F(a[i * ia])) }
#define ONE_NUMBER(NAME, F) void pk_##NAME(const float *a, ptrdiff_t ia, float k, float *z, ptrdiff_t iz, size_t n) { \
    LOOP(ia == 1 && iz == 1, z[i] = F(a[i], k), z[i * iz] = F(a[i * ia], k)) }
#define TWO(NAME, F) void pk_##NAME(const float *a, ptrdiff_t ia, const float *b, ptrdiff_t ib, float *z, ptrdiff_t iz, size_t n) { \
    LOOP(ia == 1 && ib == 1 && iz == 1, z[i] = F(a[i], b[i]), z[i * iz] = F(a[i * ia], b[i * ib])) }
#define THREE(NAME, F) void pk_##NAME(const float *a, ptrdiff_t ia, const float *b, ptrdiff_t ib, const float *c, ptrdiff_t ic, float *z, ptrdiff_t iz, size_t n) { \
    LOOP(ia == 1 && ib == 1 && ic == 1 && iz == 1, z[i] = F(a[i], b[i], c[i]), z[i * iz] = F(a[i * ia], b[i * ib], c[i * ic])) }
#define FOUR(NAME, F) void pk_##NAME(const float *a, ptrdiff_t ia, const float *b, ptrdiff_t ib, const float *c, ptrdiff_t ic, const float *d, ptrdiff_t id, float *z, ptrdiff_t iz, size_t n) { \
    LOOP(ia == 1 && ib == 1 && ic == 1 && id == 1 && iz == 1, z[i] = F(a[i], b[i], c[i], d[i]), z[i * iz] = F(a[i * ia], b[i * ib], c[i * ic], d[i * id])) }

#define SQUARE(a) (a) * (a)
#define ADD(a, b) (a) + (b)
#define SUBTRACT(a, b) (a) - (b)
#define MULTIPLY(a, b) (a) * (b)
#define DIVIDE(a, b) (a) / (b)
#define LARGER(a, b) (a) < (b) ? (b) : (a)
#define SQUARES(a, b) (a) * (a) + (b) * (b)
#define PRODUCT_AND(a, b, c) (a) * (b) + (c)
#define PRODUCTS(a, b, c, d) (a) * (b) + (c) * (d)
#define LESS_PRODUCT(a, b, c, d) (a) * (b) - (c) * (d)

ONE(square, SQUARE)
ONE_NUMBER(add_number, ADD)
ONE_NUMBER(multiply_number, MULTIPLY)
ONE_NUMBER(divide_number, DIVIDE)
ONE_NUMBER(at_least, LARGER)
TWO(add, ADD)
TWO(subtract, SUBTRACT)
TWO(multiply, MULTIPLY)
TWO(divide, DIVIDE)
TWO(squares_added, SQUARES)
THREE(multiply_add, PRODUCT_AND)
FOUR(products_added, PRODUCTS)
FOUR(products_subtracted, LESS_PRODUCT)

void pk_number_multiply_add(const float *a, ptrdiff_t ia, float k, const float *c, ptrdiff_t ic, float *z, ptrdiff_t iz, size_t n) {
    LOOP(ia == 1 && ic == 1 && iz == 1, z[i] = a[i] * k + c[i], z[i * iz] = a[i * ia] * k + c[i * ic])
}

void pk_numbers_multiply_add(const float *a, ptrdiff_t ia, float k, const float *c, ptrdiff_t ic, float m, float *z, ptrdiff_t iz, size_t n) {
    LOOP(ia == 1 && ic == 1 && iz == 1, z[i] = a[i] * k + c[i] * m, z[i * iz] = a[i * ia] * k + c[i * ic] * m)
}

void pk_ramp(float from, float step, float *z, ptrdiff_t iz, size_t n) {
    // The numbers of the places are exact up to 2^24, and far longer ramps than that nobody makes.
    LOOP(iz == 1, z[i] = from + (float)(int32_t)i * step, z[i * iz] = from + (float)i * step)
}

void pk_complex_multiply(const float *ar, const float *ai, ptrdiff_t ia, const float *br, const float *bi, ptrdiff_t ib, float *zr, float *zi, ptrdiff_t iz, size_t n, int conjugate) {
    const float sign = conjugate ? -1 : 1;
    #define TURN(A, B, Z) const float r = ar[A], q = sign * ai[A], x = br[B], y = bi[B]; zr[Z] = r * x - q * y; zi[Z] = r * y + q * x
    LOOP(ia == 1 && ib == 1 && iz == 1, TURN(i, i, i), TURN(i * ia, i * ib, i * iz))
}
