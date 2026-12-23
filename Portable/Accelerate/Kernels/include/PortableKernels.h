// The loops that do the heavy work. The Swift side in ../Swift gives them the names of Apple's library.
#pragma once
#include <stddef.h>
#include <stdint.h>

#pragma clang assume_nonnull begin

// MARK: Sums and filters, for Float and, with a d at the end, for Double. A stride follows the pointer it belongs to.

#define PK_SUMS(T, END) \
T pk_dot##END(const T *a, ptrdiff_t ia, const T *b, ptrdiff_t ib, size_t n); \
T pk_sum##END(const T *a, ptrdiff_t ia, size_t n); \
T pk_sum_squares##END(const T *a, ptrdiff_t ia, size_t n); \
T pk_sum_sizes##END(const T *a, ptrdiff_t ia, size_t n); \
T pk_largest##END(const T *a, ptrdiff_t ia, size_t n); \
T pk_smallest##END(const T *a, ptrdiff_t ia, size_t n); \
T pk_largest_size##END(const T *a, ptrdiff_t ia, size_t n); \
/* c[i] = the sum of a[i * step + k * ia] * f[k * jf] for all k below p. */ \
void pk_filter##END(const T *a, ptrdiff_t step, ptrdiff_t ia, const T *f, ptrdiff_t jf, T *c, ptrdiff_t ic, size_t n, size_t p);
PK_SUMS(float, )
PK_SUMS(double, d)

// MARK: One result for each value

#define PK_ONE(NAME) void pk_##NAME(const float *a, ptrdiff_t ia, float *z, ptrdiff_t iz, size_t n);
#define PK_ONE_NUMBER(NAME) void pk_##NAME(const float *a, ptrdiff_t ia, float k, float *z, ptrdiff_t iz, size_t n);
#define PK_TWO(NAME) void pk_##NAME(const float *a, ptrdiff_t ia, const float *b, ptrdiff_t ib, float *z, ptrdiff_t iz, size_t n);
#define PK_THREE(NAME) void pk_##NAME(const float *a, ptrdiff_t ia, const float *b, ptrdiff_t ib, const float *c, ptrdiff_t ic, float *z, ptrdiff_t iz, size_t n);
#define PK_FOUR(NAME) void pk_##NAME(const float *a, ptrdiff_t ia, const float *b, ptrdiff_t ib, const float *c, ptrdiff_t ic, const float *d, ptrdiff_t id, float *z, ptrdiff_t iz, size_t n);
PK_ONE(square)
PK_ONE_NUMBER(add_number)           // a + k
PK_ONE_NUMBER(multiply_number)      // a * k
PK_ONE_NUMBER(divide_number)        // a / k
PK_ONE_NUMBER(at_least)             // a, or k if that is larger
PK_TWO(add)
PK_TWO(subtract)                    // a - b
PK_TWO(multiply)
PK_TWO(divide)                      // a / b
PK_TWO(squares_added)               // a * a + b * b
PK_THREE(multiply_add)              // a * b + c
PK_FOUR(products_added)             // a * b + c * d
PK_FOUR(products_subtracted)        // a * b - c * d
void pk_number_multiply_add(const float *a, ptrdiff_t ia, float k, const float *c, ptrdiff_t ic, float *z, ptrdiff_t iz, size_t n);              // a * k + c
void pk_numbers_multiply_add(const float *a, ptrdiff_t ia, float k, const float *c, ptrdiff_t ic, float m, float *z, ptrdiff_t iz, size_t n);    // a * k + c * m
void pk_ramp(float from, float step, float *z, ptrdiff_t iz, size_t n);
/// (ar + i ai) * (br + i bi), or with the other sign of ai.
void pk_complex_multiply(const float *ar, const float *ai, ptrdiff_t ia, const float *br, const float *bi, ptrdiff_t ib, float *zr, float *zi, ptrdiff_t iz, size_t n, int conjugate);

// MARK: Matrices, one row after the other

/// z = k * a * b + m * z, with `rows` rows and `columns` columns in z. `ra`, `rb` and `rz` are the lengths of the rows in memory.
void pk_matrix_multiply(size_t rows, size_t columns, size_t deep, float k, const float *a, size_t ra, int turn_a, const float *b, size_t rb, int turn_b, float m, float *z, size_t rz);

// MARK: Curves

void pk_sine_cosine(float *_Nullable s, float *_Nullable c, const float *x, size_t n);
void pk_sine_cosined(double *_Nullable s, double *_Nullable c, const double *x, size_t n);
void pk_exp(float *z, const float *x, size_t n);
void pk_log(float *z, const float *x, size_t n);
void pk_tanh(float *z, const float *x, size_t n);
void pk_arctan(float *z, const float *y, const float *x, size_t n);
void pk_root(float *z, const float *x, size_t n);
void pk_one_over(float *z, const float *x, size_t n);

// MARK: Fourier transforms, for Float and, with a d at the end, for Double

#define PK_FOURIER(T, END) \
typedef struct pk_plan##END pk_plan##END; \
/* Only lengths that are a product of 2, 3 and 5. With `real` it can also transform twice as many real numbers. NULL if it can't be done. */ \
pk_plan##END *_Nullable pk_plan_make##END(size_t n, int real); \
void pk_plan_free##END(pk_plan##END *_Nullable plan); \
/* The result may be put where the input is. To go back, swap re and im on both sides. */ \
void pk_transform##END(const pk_plan##END *plan, const T *re, const T *im, T *to_re, T *to_im); \
/* 2 n real numbers, those with even numbers in re, the others in im. The result is twice the transform, with the last one in im[0]. */ \
void pk_transform_real##END(const pk_plan##END *plan, const T *re, const T *im, T *to_re, T *to_im); \
/* The way back, without a factor. */ \
void pk_transform_to_real##END(const pk_plan##END *plan, const T *re, const T *im, T *to_re, T *to_im);
PK_FOURIER(float, )
PK_FOURIER(double, d)

#pragma clang assume_nonnull end
