// Sums, products and filters. Included twice: T is the number, V four of them, END what the names end with.

#define NAMED(name) JOIN(name, END)

/// Four numbers with gaps between them.
#define APART(a, ia) (V){ (a)[(ptrdiff_t)i * (ia)], (a)[(ptrdiff_t)(i + 1) * (ia)], (a)[(ptrdiff_t)(i + 2) * (ia)], (a)[(ptrdiff_t)(i + 3) * (ia)] }

/// Goes through the numbers sixteen at a time and adds them up in four places. With strides, only four at a time.
#define ADD_UP(ONE_AFTER_THE_OTHER, FOUR, FOUR_APART, SINGLE) \
    size_t i = 0; \
    V p = 0; \
    if (ONE_AFTER_THE_OTHER) { \
        V q = 0, r = 0, s = 0; \
        for (; i + 16 <= n; i += 16) { p += FOUR(i); q += FOUR(i + 4); r += FOUR(i + 8); s += FOUR(i + 12); } \
        p = (p + q) + (r + s); \
        for (; i + 4 <= n; i += 4) p += FOUR(i); \
    } else for (; i + 4 <= n; i += 4) p += FOUR_APART; \
    T sum = SUM(p); \
    for (; i < n; i++) sum += SINGLE; \
    return sum;

#define FOUR(i) (LOAD(a + (i)) * LOAD(b + (i)))
T NAMED(pk_dot)(const T *a, ptrdiff_t ia, const T *b, ptrdiff_t ib, size_t n) { ADD_UP(ia == 1 && ib == 1, FOUR, APART(a, ia) * APART(b, ib), a[(ptrdiff_t)i * ia] * b[(ptrdiff_t)i * ib]) }
#undef FOUR
#define FOUR(i) LOAD(a + (i))
T NAMED(pk_sum)(const T *a, ptrdiff_t ia, size_t n) { ADD_UP(ia == 1, FOUR, APART(a, ia), a[(ptrdiff_t)i * ia]) }
#undef FOUR
#define SQUARE(x) ({ __auto_type x_ = (x); x_ * x_; })
#define FOUR(i) SQUARE(LOAD(a + (i)))
T NAMED(pk_sum_squares)(const T *a, ptrdiff_t ia, size_t n) { ADD_UP(ia == 1, FOUR, SQUARE(APART(a, ia)), SQUARE(a[(ptrdiff_t)i * ia])) }
#undef FOUR
#undef SQUARE
#define FOUR(i) __builtin_elementwise_abs(LOAD(a + (i)))
T NAMED(pk_sum_sizes)(const T *a, ptrdiff_t ia, size_t n) { ADD_UP(ia == 1, FOUR, __builtin_elementwise_abs(APART(a, ia)), __builtin_elementwise_abs(a[(ptrdiff_t)i * ia])) }
#undef FOUR
#undef APART

/// The most extreme number. `VALUE` is done to each number first.
#define EXTREME(START, CHOOSE, VALUE) \
    size_t i = 0; T best = START; \
    if (ia == 1 && n >= 16) { \
        V p = best, q = p, r = p, s = p; \
        for (; i + 16 <= n; i += 16) { \
            p = CHOOSE(p, VALUE(LOAD(a + i))); q = CHOOSE(q, VALUE(LOAD(a + i + 4))); \
            r = CHOOSE(r, VALUE(LOAD(a + i + 8))); s = CHOOSE(s, VALUE(LOAD(a + i + 12))); \
        } \
        p = CHOOSE(CHOOSE(p, q), CHOOSE(r, s)); \
        best = CHOOSE(CHOOSE(p.x, p.y), CHOOSE(p.z, p.w)); \
    } \
    for (; i < n; i++) best = CHOOSE(best, VALUE(a[(ptrdiff_t)i * ia])); \
    return best;
#define SAME(x) (x)
T NAMED(pk_largest)(const T *a, ptrdiff_t ia, size_t n) { EXTREME(-INFINITY, __builtin_elementwise_max, SAME) }
T NAMED(pk_smallest)(const T *a, ptrdiff_t ia, size_t n) { EXTREME(INFINITY, __builtin_elementwise_min, SAME) }
T NAMED(pk_largest_size)(const T *a, ptrdiff_t ia, size_t n) { EXTREME(0, LARGER_OR_NONE, __builtin_elementwise_abs) }
#undef SAME
#undef EXTREME
#undef ADD_UP

/// Four results at a time share the reading of the filter, and need no adding up of their own.
#define FILTER(NAME, VALUES, VALUE) \
static void NAME(const T *a, ptrdiff_t step, const T *f, T *c, ptrdiff_t ic, size_t n, size_t p) { \
    size_t i = 0; \
    for (; i + 4 <= n; i += 4) { \
        const T *a0 = a + (ptrdiff_t)i * step, *a1 = a0 + step, *a2 = a1 + step, *a3 = a2 + step; \
        V s0 = 0, s1 = 0, s2 = 0, s3 = 0, t0 = 0, t1 = 0, t2 = 0, t3 = 0; \
        size_t k = 0; \
        for (; k + 8 <= p; k += 8) { \
            V w = VALUES(k); \
            s0 += w * LOAD(a0 + k); s1 += w * LOAD(a1 + k); s2 += w * LOAD(a2 + k); s3 += w * LOAD(a3 + k); \
            w = VALUES(k + 4); \
            t0 += w * LOAD(a0 + k + 4); t1 += w * LOAD(a1 + k + 4); t2 += w * LOAD(a2 + k + 4); t3 += w * LOAD(a3 + k + 4); \
        } \
        s0 += t0; s1 += t1; s2 += t2; s3 += t3; \
        for (; k + 4 <= p; k += 4) { \
            V w = VALUES(k); \
            s0 += w * LOAD(a0 + k); s1 += w * LOAD(a1 + k); s2 += w * LOAD(a2 + k); s3 += w * LOAD(a3 + k); \
        } \
        V r = SUMS(s0, s1, s2, s3); \
        for (; k < p; k++) r += VALUE(k) * (V){ a0[k], a1[k], a2[k], a3[k] }; \
        if (ic == 1) STORE(c + i, r); \
        else { T *z = c + (ptrdiff_t)i * ic; z[0] = r.x; z[ic] = r.y; z[2 * ic] = r.z; z[3 * ic] = r.w; } \
    } \
    for (; i < n; i++) { \
        const T *from = a + (ptrdiff_t)i * step; \
        V s = 0; size_t k = 0; \
        for (; k + 4 <= p; k += 4) s += VALUES(k) * LOAD(from + k); \
        T r = SUM(s); \
        for (; k < p; k++) r += VALUE(k) * from[k]; \
        c[(ptrdiff_t)i * ic] = r; \
    } \
}
#define VALUES(k) LOAD(f + (k))
#define VALUE(k) f[k]
FILTER(NAMED(forwards), VALUES, VALUE)
#undef VALUES
#undef VALUE
#define VALUES(k) LOAD(f - (k) - 3).wzyx
#define VALUE(k) f[-(ptrdiff_t)(k)]
FILTER(NAMED(backwards), VALUES, VALUE)
#undef VALUES
#undef VALUE
#undef FILTER

void NAMED(pk_filter)(const T *a, ptrdiff_t step, ptrdiff_t ia, const T *f, ptrdiff_t jf, T *c, ptrdiff_t ic, size_t n, size_t p) {
    if (ia == 1 && jf == 1) NAMED(forwards)(a, step, f, c, ic, n, p);
    else if (ia == 1 && jf == -1) NAMED(backwards)(a, step, f, c, ic, n, p);
    else for (size_t i = 0; i < n; i++) c[(ptrdiff_t)i * ic] = NAMED(pk_dot)(a + (ptrdiff_t)i * step, ia, f, jf, p);
}
#undef NAMED
