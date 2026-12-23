// Sine, exponential function and the like, four at a time. The numbers of the polynomials are our own: the smallest possible
// largest error over the stretch they are used for (Remez), found with scripts of a few lines. What a curve can't do in
// this way, very large numbers and those that are none, goes one by one to the system's own functions.
#include "vectors.h"

#define ANY(mask) (__builtin_reduce_or(mask) != 0)
#define CHOOSE(mask, yes, no) ((float4)(((int4)(yes) & (mask)) | ((int4)(no) & ~(mask))))
#define SIZE(x) __builtin_elementwise_abs(x)

/// Calls `FOUR(from, to)` for each four, and once more with a filled-up four for the rest.
#define IN_FOURS(n, FOUR_ONE_BY_ONE) \
    size_t i = 0; \
    for (; i + 4 <= n; i += 4) { FOUR_ONE_BY_ONE(4) } \
    if (i < n) { const size_t rest = n - i; FOUR_ONE_BY_ONE(rest) }

INLINE float4 some(const float *p, size_t n) { if (n == 4) return load_f(p); float4 v = 0; memcpy(&v, p, n * sizeof *p); return v; }
INLINE void put(float *p, float4 v, size_t n) { if (n == 4) store_f(p, v); else memcpy(p, &v, n * sizeof *p); }

// MARK: Sine and cosine

/// The quarter turn nearest to each angle, and what is left of the angle. Worked out with doubles and with pi / 2 in two parts,
/// the first short enough that its multiples are exact, so nothing is lost for angles up to a million.
INLINE float4 without_quarters(float4 x, int4 *quarter) {
    const double turn = 0.63661977236758134308, long_part = 1.57079632673412561417, short_part = 6.07710050650619224932e-11, whole = 6755399441055744.0;   // 2 / pi, pi / 2, 1.5 * 2^52
    const double4 d = __builtin_convertvector(x, double4), k = d * turn + whole, r = (d - (k - whole) * long_part) - (k - whole) * short_part;
    *quarter = __builtin_convertvector((long4)k, int4);          // the whole number is in the last bits
    return __builtin_convertvector(r, float4);
}

void pk_sine_cosine(float *sines, float *cosines, const float *x, size_t n) {
    #define FOUR(count) { \
        const float4 a = some(x + i, count); \
        int4 q; const float4 r = without_quarters(a, &q), z = r * r; \
        const float4 s = r + r * z * (-0.166666546f + z * (0.00833215505f + z * -0.000195140844f)); \
        const float4 c = 1 + z * (-0.5f + z * (0.0416666463f + z * (-0.00138873371f + z * 2.44348461e-05f))); \
        const int4 odd = -(q & 1); \
        float4 sine = (float4)((int4)CHOOSE(odd, c, s) ^ ((q & 2) << 30)), cosine = (float4)((int4)CHOOSE(odd, s, c) ^ (((q + 1) & 2) << 30)); \
        if (__builtin_expect(ANY(~(SIZE(a) < 1e6f)), 0)) \
            for (int k = 0; k < 4; k++) if (!(fabsf(a[k]) < 1e6f)) { sine[k] = sinf(a[k]); cosine[k] = cosf(a[k]); } \
        if (sines) put(sines + i, sine, count); \
        if (cosines) put(cosines + i, cosine, count); \
    }
    IN_FOURS(n, FOUR)
    #undef FOUR
}

void pk_sine_cosined(double *sines, double *cosines, const double *x, size_t n) {
    for (size_t i = 0; i < n; i++) {
        const double a = x[i];
        if (sines) sines[i] = sin(a);
        if (cosines) cosines[i] = cos(a);
    }
}

// MARK: Exponential function and logarithm

/// e^x for x between -87 and 87.
INLINE float4 power_of_e(float4 x) {
    const float4 k = x * 1.44269504f + 12582912.0f, whole = k - 12582912.0f;      // 1.5 * 2^23: the whole number ends up in the last bits
    const float4 r = (x - whole * 0.693145752f) - whole * 1.42860677e-06f;        // ln 2 in two parts
    const float4 p = 1 + (r + r * r * (0.50000001f + r * (0.166665129f + r * (0.0416661873f + r * (0.00836959819f + r * 0.00139517166f)))));
    return (float4)((int4)p + ((int4)k << 23));
}

void pk_exp(float *z, const float *x, size_t n) {
    #define FOUR(count) { \
        const float4 a = some(x + i, count); \
        float4 r = power_of_e(a); \
        if (__builtin_expect(ANY(~(SIZE(a) < 87.0f)), 0)) for (int k = 0; k < 4; k++) if (!(fabsf(a[k]) < 87.0f)) r[k] = expf(a[k]); \
        put(z + i, r, count); \
    }
    IN_FOURS(n, FOUR)
    #undef FOUR
}

void pk_log(float *z, const float *x, size_t n) {
    // The number as m * 2^e, with m between the root of 1/2 and the root of 2.
    #define FOUR(count) { \
        const float4 a = some(x + i, count); \
        const int4 e = ((int4)a - 0x3f3504f3) >> 23; \
        const float4 f = (float4)((int4)a - (e << 23)) - 1, k = __builtin_convertvector(e, float4), g = f * f; \
        const float4 p = 0.333333102f + f * (-0.249999864f + f * (0.200022418f + f * (-0.166692715f + f * (0.142183363f + f * (-0.123837806f + f * (0.118749939f + f * (-0.1179417f + f * 0.0691585651f))))))); \
        float4 r = f + (g * f * p - 0.5f * g + k * 1.42860677e-06f) + k * 0.693145752f; \
        const int4 odd = ~((a >= 1.17549435e-38f) & (a < INFINITY)); \
        if (__builtin_expect(ANY(odd), 0)) for (int j = 0; j < 4; j++) if (odd[j]) r[j] = logf(a[j]); \
        put(z + i, r, count); \
    }
    IN_FOURS(n, FOUR)
    #undef FOUR
}

void pk_tanh(float *z, const float *x, size_t n) {
    #define FOUR(count) { \
        const float4 a = some(x + i, count), s = SIZE(a), q = a * a; \
        const float4 small = a + a * q * (-0.333332839f + q * (0.133314913f + q * (-0.0537434972f + q * (0.0206505848f + q * -0.00571704255f)))); \
        const float4 large = 1 - 2 / (power_of_e(2 * CHOOSE(s < 10.0f, s, (float4)10.0f)) + 1); \
        put(z + i, CHOOSE(s > 0.625f, (float4)((int4)large | ((int4)a & (int4)0x80000000)), small), count); \
    }
    IN_FOURS(n, FOUR)
    #undef FOUR
}

// MARK: Angle

void pk_arctan(float *z, const float *y, const float *x, size_t n) {
    #define FOUR(count) { \
        const float4 u = some(x + i, count), v = some(y + i, count), w = SIZE(u), h = SIZE(v); \
        const int4 steep = h > w; \
        const float4 longer = CHOOSE(steep, h, w), t = CHOOSE(steep, w, h) / CHOOSE(longer == 0, (float4)1.0f, longer), q = t * t; \
        float4 r = t + t * q * (-0.333333019f + q * (0.199986386f + q * (-0.142652453f + q * (0.109575758f + q * (-0.0841945796f + q * (0.0582345302f + q * (-0.0314556819f + q * (0.0110644305f + q * -0.00182721065f)))))))); \
        r = CHOOSE(steep, 1.57079633f - r, r); \
        r = CHOOSE((int4)u < 0, 3.14159265f - r, r); \
        r = (float4)((int4)r | ((int4)v & (int4)0x80000000)); \
        const int4 odd = ~(longer < INFINITY) | (w != w) | (h != h); \
        if (__builtin_expect(ANY(odd), 0)) for (int k = 0; k < 4; k++) if (odd[k]) r[k] = atan2f(v[k], u[k]); \
        put(z + i, r, count); \
    }
    IN_FOURS(n, FOUR)
    #undef FOUR
}

// MARK: Root and reciprocal

void pk_root(float *z, const float *x, size_t n) {
    #define FOUR(count) put(z + i, __builtin_elementwise_sqrt(some(x + i, count)), count);
    IN_FOURS(n, FOUR)
    #undef FOUR
}

void pk_one_over(float *z, const float *x, size_t n) {
    #pragma clang loop vectorize(assume_safety)
    for (size_t i = 0; i < n; i++) z[i] = 1 / x[i];
}
