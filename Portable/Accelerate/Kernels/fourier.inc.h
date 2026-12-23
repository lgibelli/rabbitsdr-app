// Fourier transforms. Included twice: T is the number, V four of them, END what the names end with.
//
// A length of 4 * m is taken apart into four transforms of length m, those in the same way, and so on (3 and 5 likewise).
// Each pass writes its results in an order in which they are sorted at the end without a pass of its own (Stockham).
// After the first pass everything comes in runs of at least four, so four numbers can be worked on at a time.

#define NAMED(name) JOIN(name, END)

typedef struct { int radix; size_t n; const T *turns; } NAMED(pass);

struct NAMED(pk_plan) {
    size_t n;
    int count;
    NAMED(pass) passes[24];
    T *turns;           // for all passes
    T *real_turns;      // for the step between n complex and 2 n real numbers
    T *spare;           // room for 2 n numbers. Whoever uses it takes it away meanwhile.
};

/// cos and sin of `k` nths of a turn. Only angles up to an eighth are ever calculated, the others follow from them.
static void NAMED(turn)(size_t k, size_t n, T *c, T *s) {
    const double quarter = (double)n / 4;
    double at = (double)(k % n), x, y;
    const int quarters = (int)(at / quarter);
    at -= quarters * quarter;
    if (at <= quarter / 2) { const double a = 2 * 3.14159265358979323846 * at / (double)n; x = cos(a); y = sin(a); }
    else { const double a = 2 * 3.14159265358979323846 * (quarter - at) / (double)n; x = sin(a); y = cos(a); }
    switch (quarters & 3) {
        case 0: *c = (T)x; *s = (T)y; break;
        case 1: *c = (T)-y; *s = (T)x; break;
        case 2: *c = (T)-x; *s = (T)-y; break;
        default: *c = (T)y; *s = (T)-x;
    }
}

NAMED(pk_plan) *NAMED(pk_plan_make)(size_t n, int real) {
    NAMED(pk_plan) *plan = calloc(1, sizeof *plan);
    if (!plan || !n) { free(plan); return NULL; }
    plan->n = n;
    size_t numbers = 0;
    for (size_t left = n; left > 1;) {
        const int radix = left == 8 ? 8 : left % 4 == 0 ? 4 : left % 2 == 0 ? 2 : left % 3 == 0 ? 3 : left % 5 == 0 ? 5 : 0;
        if (!radix || plan->count == 24) { free(plan); return NULL; }
        plan->passes[plan->count++] = (NAMED(pass)){ radix, left, NULL };
        left /= (size_t)radix;
        numbers += 2 * (size_t)(radix - 1) * left;
    }
    plan->turns = malloc((numbers + 1) * sizeof(T));
    plan->spare = malloc(2 * n * sizeof(T));
    plan->real_turns = real ? malloc(2 * (n / 2 + 1) * sizeof(T)) : NULL;
    if (!plan->turns || !plan->spare || (real && !plan->real_turns)) { NAMED(pk_plan_free)(plan); return NULL; }
    T *to = plan->turns;
    for (int i = 0; i < plan->count; i++) {
        NAMED(pass) *pass = &plan->passes[i];
        const size_t m = pass->n / (size_t)pass->radix;
        pass->turns = to;
        for (size_t k = 1; k < (size_t)pass->radix; k++, to += 2 * m) for (size_t p = 0; p < m; p++) NAMED(turn)(k * p, pass->n, to + p, to + m + p);
    }
    if (real) for (size_t k = 0; k <= n / 2; k++) NAMED(turn)(k, 2 * n, plan->real_turns + k, plan->real_turns + n / 2 + 1 + k);
    return plan;
}

void NAMED(pk_plan_free)(NAMED(pk_plan) *plan) {
    if (!plan) return;
    free(plan->turns); free(plan->real_turns); free(plan->spare); free(plan);
}

// MARK: Passes

// x * (c - i s), the way forward.
#define TURNED(xr, xi, c, s, yr, yi) yr = (xr) * (c) + (xi) * (s); yi = (xi) * (c) - (xr) * (s)
#define GET_ONE(p) (*(p))
#define PUT_ONE(p, v) (*(p) = (v))

#define FOUR_IN(R, GET, k) \
    const R ar = GET(xr + (k)), br = GET(xr + (k) + d), cr = GET(xr + (k) + 2 * d), dr = GET(xr + (k) + 3 * d); \
    const R ai = GET(xi + (k)), bi = GET(xi + (k) + d), ci = GET(xi + (k) + 2 * d), di = GET(xi + (k) + 3 * d); \
    const R sr = ar + cr, si = ai + ci, tr = ar - cr, ti = ai - ci, ur = br + dr, ui = bi + di, vr = bi - di, vi = dr - br;    /* v = -i (b - d) */

static void NAMED(first_by_four)(size_t n, const T *w, const T *xr, const T *xi, T *yr, T *yi) {
    const size_t m = n / 4, d = m;
    size_t p = 0;
    for (; p + 4 <= m; p += 4) {
        FOUR_IN(V, LOAD, p)
        V fr[4], fi[4];
        fr[0] = sr + ur; fi[0] = si + ui;
        TURNED(tr + vr, ti + vi, LOAD(w + p), LOAD(w + m + p), fr[1], fi[1]);
        TURNED(sr - ur, si - ui, LOAD(w + 2 * m + p), LOAD(w + 3 * m + p), fr[2], fi[2]);
        TURNED(tr - vr, ti - vi, LOAD(w + 4 * m + p), LOAD(w + 5 * m + p), fr[3], fi[3]);
        #define ACROSS(f, to) { \
            const V g = LOW(f[0], f[2]), h = LOW(f[1], f[3]), k = HIGH(f[0], f[2]), l = HIGH(f[1], f[3]); \
            STORE(to, LOW(g, h)); STORE(to + 4, HIGH(g, h)); STORE(to + 8, LOW(k, l)); STORE(to + 12, HIGH(k, l)); }
        ACROSS(fr, yr + 4 * p)
        ACROSS(fi, yi + 4 * p)
        #undef ACROSS
    }
    for (; p < m; p++) {
        FOUR_IN(T, GET_ONE, p)
        T *r = yr + 4 * p, *i = yi + 4 * p;
        r[0] = sr + ur; i[0] = si + ui;
        TURNED(tr + vr, ti + vi, w[p], w[m + p], r[1], i[1]);
        TURNED(sr - ur, si - ui, w[2 * m + p], w[3 * m + p], r[2], i[2]);
        TURNED(tr - vr, ti - vi, w[4 * m + p], w[5 * m + p], r[3], i[3]);
    }
}

static void NAMED(by_four)(size_t n, size_t s, const T *w, const T *xr, const T *xi, T *yr, T *yi) {
    const size_t m = n / 4, d = m * s;
    #define PLAIN(R, GET, PUT) { FOUR_IN(R, GET, q) \
        PUT(yr + q, sr + ur); PUT(yi + q, si + ui); PUT(yr + s + q, tr + vr); PUT(yi + s + q, ti + vi); \
        PUT(yr + 2 * s + q, sr - ur); PUT(yi + 2 * s + q, si - ui); PUT(yr + 3 * s + q, tr - vr); PUT(yi + 3 * s + q, ti - vi); }
    size_t q = 0;
    for (; q + 4 <= s; q += 4) PLAIN(V, LOAD, STORE)
    for (; q < s; q++) PLAIN(T, GET_ONE, PUT_ONE)
    #undef PLAIN
    for (size_t p = 1; p < m; p++) {
        const T c1 = w[p], s1 = w[m + p], c2 = w[2 * m + p], s2 = w[3 * m + p], c3 = w[4 * m + p], s3 = w[5 * m + p];
        xr += s; xi += s; yr += 4 * s; yi += 4 * s;
        #define TURNING(R, GET, PUT) { FOUR_IN(R, GET, q) \
            R r1, i1, r2, i2, r3, i3; \
            TURNED(tr + vr, ti + vi, c1, s1, r1, i1); TURNED(sr - ur, si - ui, c2, s2, r2, i2); TURNED(tr - vr, ti - vi, c3, s3, r3, i3); \
            PUT(yr + q, sr + ur); PUT(yi + q, si + ui); PUT(yr + s + q, r1); PUT(yi + s + q, i1); \
            PUT(yr + 2 * s + q, r2); PUT(yi + 2 * s + q, i2); PUT(yr + 3 * s + q, r3); PUT(yi + 3 * s + q, i3); }
        for (q = 0; q + 4 <= s; q += 4) TURNING(V, LOAD, STORE)
        for (; q < s; q++) TURNING(T, GET_ONE, PUT_ONE)
        #undef TURNING
    }
}

/// Only as the last pass, so nothing has to be turned any more: eight numbers at a time, each `s` apart.
static void NAMED(last_by_eight)(size_t s, const T *xr, const T *xi, T *yr, T *yi) {
    const T h = (T)0.70710678118654752440;
    // Four numbers a, b, c, d, and where their transform goes.
    #define OF_FOUR(R, PUT, a, b, c, d, y0, y1, y2, y3) { \
        const R sr = a##r + c##r, si = a##i + c##i, tr = a##r - c##r, ti = a##i - c##i, ur = b##r + d##r, ui = b##i + d##i, vr = b##i - d##i, vi = d##r - b##r; \
        PUT(yr + (y0) * s + q, sr + ur); PUT(yi + (y0) * s + q, si + ui); PUT(yr + (y1) * s + q, tr + vr); PUT(yi + (y1) * s + q, ti + vi); \
        PUT(yr + (y2) * s + q, sr - ur); PUT(yi + (y2) * s + q, si - ui); PUT(yr + (y3) * s + q, tr - vr); PUT(yi + (y3) * s + q, ti - vi); }
    #define HALVES(R, GET, a, e, k) \
        const R a##0r = GET(xr + (k) * s + q), a##0i = GET(xi + (k) * s + q), a##1r = GET(xr + ((k) + 4) * s + q), a##1i = GET(xi + ((k) + 4) * s + q); \
        const R a##r = a##0r + a##1r, a##i = a##0i + a##1i, e##0r = a##0r - a##1r, e##0i = a##0i - a##1i;
    #define EIGHT(R, GET, PUT) { \
        HALVES(R, GET, a, e, 0) HALVES(R, GET, b, f, 1) HALVES(R, GET, c, g, 2) HALVES(R, GET, d, l, 3) \
        const R er = e0r, ei = e0i, fr = h * (f0r + f0i), fi = h * (f0i - f0r), gr = g0i, gi = -g0r, lr = h * (l0i - l0r), li = -h * (l0r + l0i); \
        OF_FOUR(R, PUT, a, b, c, d, 0, 2, 4, 6) OF_FOUR(R, PUT, e, f, g, l, 1, 3, 5, 7) }
    size_t q = 0;
    for (; q + 4 <= s; q += 4) EIGHT(V, LOAD, STORE)
    for (; q < s; q++) EIGHT(T, GET_ONE, PUT_ONE)
    #undef EIGHT
    #undef HALVES
    #undef OF_FOUR
}

static void NAMED(by_two)(size_t n, size_t s, const T *w, const T *xr, const T *xi, T *yr, T *yi) {
    const size_t m = n / 2, d = m * s;
    for (size_t p = 0; p < m; p++, xr += s, xi += s, yr += 2 * s, yi += 2 * s) {
        const T c1 = w[p], s1 = w[m + p];
        size_t q = 0;
        #define TWO(R, GET, PUT) { \
            const R ar = GET(xr + q), ai = GET(xi + q), br = GET(xr + d + q), bi = GET(xi + d + q), tr = ar - br, ti = ai - bi; \
            R r1, i1; TURNED(tr, ti, c1, s1, r1, i1); \
            PUT(yr + q, ar + br); PUT(yi + q, ai + bi); PUT(yr + s + q, r1); PUT(yi + s + q, i1); }
        for (; q + 4 <= s; q += 4) TWO(V, LOAD, STORE)
        for (; q < s; q++) TWO(T, GET_ONE, PUT_ONE)
        #undef TWO
    }
}

static void NAMED(by_three)(size_t n, size_t s, const T *w, const T *xr, const T *xi, T *yr, T *yi) {
    const size_t m = n / 3, d = m * s;
    const T h = (T)0.86602540378443864676;          // sin 60°
    for (size_t p = 0; p < m; p++, xr += s, xi += s, yr += 3 * s, yi += 3 * s) {
        const T c1 = w[p], s1 = w[m + p], c2 = w[2 * m + p], s2 = w[3 * m + p];
        size_t q = 0;
        #define THREE(R, GET, PUT) { \
            const R ar = GET(xr + q), ai = GET(xi + q), br = GET(xr + d + q), bi = GET(xi + d + q), cr = GET(xr + 2 * d + q), ci = GET(xi + 2 * d + q); \
            const R sr = br + cr, si = bi + ci, tr = ar - (T)0.5 * sr, ti = ai - (T)0.5 * si, ur = h * (bi - ci), ui = h * (cr - br); \
            R r1, i1, r2, i2; TURNED(tr + ur, ti + ui, c1, s1, r1, i1); TURNED(tr - ur, ti - ui, c2, s2, r2, i2); \
            PUT(yr + q, ar + sr); PUT(yi + q, ai + si); PUT(yr + s + q, r1); PUT(yi + s + q, i1); PUT(yr + 2 * s + q, r2); PUT(yi + 2 * s + q, i2); }
        for (; q + 4 <= s; q += 4) THREE(V, LOAD, STORE)
        for (; q < s; q++) THREE(T, GET_ONE, PUT_ONE)
        #undef THREE
    }
}

static void NAMED(by_five)(size_t n, size_t s, const T *w, const T *xr, const T *xi, T *yr, T *yi) {
    const size_t m = n / 5, d = m * s;
    // cos and sin of 72° and 144°
    const T c72 = (T)0.30901699437494742410, c144 = (T)-0.80901699437494742410, s72 = (T)0.95105651629515357212, s144 = (T)0.58778525229247312917;
    for (size_t p = 0; p < m; p++, xr += s, xi += s, yr += 5 * s, yi += 5 * s) {
        T c[4], z[4];
        for (size_t k = 0; k < 4; k++) { c[k] = w[2 * k * m + p]; z[k] = w[(2 * k + 1) * m + p]; }
        size_t q = 0;
        #define FIVE(R, GET, PUT) { \
            const R ar = GET(xr + q), ai = GET(xi + q), br = GET(xr + d + q), bi = GET(xi + d + q), cr = GET(xr + 2 * d + q), ci = GET(xi + 2 * d + q); \
            const R dr = GET(xr + 3 * d + q), di = GET(xi + 3 * d + q), er = GET(xr + 4 * d + q), ei = GET(xi + 4 * d + q); \
            const R fr = br + er, fi = bi + ei, gr = cr + dr, gi = ci + di, hr = bi - ei, hi = er - br, kr = ci - di, ki = dr - cr; \
            const R t1r = ar + c72 * fr + c144 * gr, t1i = ai + c72 * fi + c144 * gi, t2r = ar + c144 * fr + c72 * gr, t2i = ai + c144 * fi + c72 * gi; \
            const R u1r = s72 * hr + s144 * kr, u1i = s72 * hi + s144 * ki, u2r = s144 * hr - s72 * kr, u2i = s144 * hi - s72 * ki; \
            R r1, i1, r2, i2, r3, i3, r4, i4; \
            TURNED(t1r + u1r, t1i + u1i, c[0], z[0], r1, i1); TURNED(t2r + u2r, t2i + u2i, c[1], z[1], r2, i2); \
            TURNED(t2r - u2r, t2i - u2i, c[2], z[2], r3, i3); TURNED(t1r - u1r, t1i - u1i, c[3], z[3], r4, i4); \
            PUT(yr + q, ar + fr + gr); PUT(yi + q, ai + fi + gi); PUT(yr + s + q, r1); PUT(yi + s + q, i1); PUT(yr + 2 * s + q, r2); PUT(yi + 2 * s + q, i2); \
            PUT(yr + 3 * s + q, r3); PUT(yi + 3 * s + q, i3); PUT(yr + 4 * s + q, r4); PUT(yi + 4 * s + q, i4); }
        for (; q + 4 <= s; q += 4) FIVE(V, LOAD, STORE)
        for (; q < s; q++) FIVE(T, GET_ONE, PUT_ONE)
        #undef FIVE
    }
}

// MARK: The whole

void NAMED(pk_transform)(const NAMED(pk_plan) *plan, const T *re, const T *im, T *to_re, T *to_im) {
    const size_t n = plan->n;
    if (plan->count == 0) { const T r = *re, i = *im; *to_re = r; *to_im = i; return; }
    // Another thread may be using the same plan and have the room. Then this one makes its own.
    T **place = &((NAMED(pk_plan) *)plan)->spare, *room = NULL;
    if (plan->count > 1) { room = __atomic_exchange_n(place, NULL, __ATOMIC_ACQUIRE); if (!room) room = malloc(2 * n * sizeof(T)); if (!room) abort(); }
    const T *xr = re, *xi = im;
    size_t s = 1;
    for (int i = 0; i < plan->count; i++) {
        const NAMED(pass) *pass = &plan->passes[i];
        // To the spare room and back again. The last pass reads and writes the same places, so it can stay where it is.
        const int there = i % 2 == 0 && i + 1 < plan->count;
        T *yr = there ? room : to_re, *yi = there ? room + n : to_im;
        switch (pass->radix) {
            case 4: if (s == 1) NAMED(first_by_four)(pass->n, pass->turns, xr, xi, yr, yi); else NAMED(by_four)(pass->n, s, pass->turns, xr, xi, yr, yi); break;
            case 8: NAMED(last_by_eight)(s, xr, xi, yr, yi); break;
            case 2: NAMED(by_two)(pass->n, s, pass->turns, xr, xi, yr, yi); break;
            case 3: NAMED(by_three)(pass->n, s, pass->turns, xr, xi, yr, yi); break;
            case 5: NAMED(by_five)(pass->n, s, pass->turns, xr, xi, yr, yi); break;
        }
        s *= (size_t)pass->radix; xr = yr; xi = yi;
    }
    if (room) free(__atomic_exchange_n(place, room, __ATOMIC_RELEASE));
}

/// The step between the transform of n complex numbers and that of 2 n real ones. `back` is -1 for the way back, otherwise 1.
static void NAMED(unfold)(const NAMED(pk_plan) *plan, const T *xr, const T *xi, T *yr, T *yi, T back) {
    const size_t n = plan->n;
    const T *c = plan->real_turns, *s = c + n / 2 + 1;
    size_t k = 1;
    #define PAIR(R, GET, TURN, PUT, BACKWARDS, j) { \
        const R w = back * GET(c + k), t = GET(s + k), ar = GET(xr + k), ai = GET(xi + k), br = TURN(GET(xr + (j))), bi = -TURN(GET(xi + (j))); \
        const R er = ar + br, ei = ai + bi, dr = ar - br, di = ai - bi, zr = w * di - t * dr, zi = -(t * di) - w * dr; \
        const R lr = er - zr, li = zi - ei; \
        PUT(yr + k, er + zr); PUT(yi + k, ei + zi); PUT(yr + (j), TURN(lr)); PUT(yi + (j), TURN(li)); }
    #define REVERSED(v) (v).wzyx
    #define AS_IT_IS(v) (v)
    for (; 2 * (k + 3) < n; k += 4) PAIR(V, LOAD, REVERSED, STORE, REVERSED, n - k - 3)
    for (; 2 * k <= n; k++) PAIR(T, GET_ONE, AS_IT_IS, PUT_ONE, AS_IT_IS, n - k)
    #undef PAIR
}

void NAMED(pk_transform_real)(const NAMED(pk_plan) *plan, const T *re, const T *im, T *to_re, T *to_im) {
    NAMED(pk_transform)(plan, re, im, to_re, to_im);
    const T r = to_re[0], i = to_im[0];
    NAMED(unfold)(plan, to_re, to_im, to_re, to_im, 1);
    to_re[0] = 2 * (r + i); to_im[0] = 2 * (r - i);
}

void NAMED(pk_transform_to_real)(const NAMED(pk_plan) *plan, const T *re, const T *im, T *to_re, T *to_im) {
    const T r = re[0], i = im[0];
    NAMED(unfold)(plan, re, im, to_re, to_im, -1);
    to_re[0] = r + i; to_im[0] = r - i;
    NAMED(pk_transform)(plan, to_im, to_re, to_im, to_re);
}

#undef REVERSED
#undef AS_IT_IS
#undef FOUR_IN
#undef TURNED
#undef GET_ONE
#undef PUT_ONE
#undef NAMED
