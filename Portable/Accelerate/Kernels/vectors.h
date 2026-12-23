// Four numbers at a time, in the way clang offers on every processor: NEON, SSE, or plain code where there is neither.
#pragma once
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "PortableKernels.h"

// a * b + c may become one instruction where the processor has it.
#pragma STDC FP_CONTRACT ON

typedef float   float4  __attribute__((ext_vector_type(4)));
typedef double  double2 __attribute__((ext_vector_type(2)));
typedef double  double4 __attribute__((ext_vector_type(4)));
typedef int32_t int4    __attribute__((ext_vector_type(4)));
typedef int64_t long4   __attribute__((ext_vector_type(4)));

// How such vectors are handed from function to function doesn't matter, because these functions are never really called.
#pragma clang diagnostic ignored "-Wpsabi"
#define INLINE static inline __attribute__((always_inline))

// memcpy because the addresses need not be multiples of 16.
INLINE float4 load_f(const float *p) { float4 v; memcpy(&v, p, sizeof v); return v; }
INLINE double4 load_d(const double *p) { double4 v; memcpy(&v, p, sizeof v); return v; }
INLINE void store_f(float *p, float4 v) { memcpy(p, &v, sizeof v); }
INLINE void store_d(double *p, double4 v) { memcpy(p, &v, sizeof v); }

// From each pair of neighbours the first, or the second.
#define EVEN(a, b) __builtin_shufflevector(a, b, 0, 2, 4, 6)
#define ODD(a, b) __builtin_shufflevector(a, b, 1, 3, 5, 7)
#define LOW(a, b) __builtin_shufflevector(a, b, 0, 4, 1, 5)
#define HIGH(a, b) __builtin_shufflevector(a, b, 2, 6, 3, 7)
/// The sums of four vectors, side by side.
#define SUMS(a, b, c, d) ({ __auto_type ab_ = EVEN(a, b) + ODD(a, b); __auto_type cd_ = EVEN(c, d) + ODD(c, d); EVEN(ab_, cd_) + ODD(ab_, cd_); })
#define SUM(a) ({ __auto_type v_ = (a); (v_.x + v_.y) + (v_.z + v_.w); })

/// The larger one, or no number if one of the two is none.
#if __has_builtin(__builtin_elementwise_maximum)
#define LARGER_OR_NONE(a, b) __builtin_elementwise_maximum(a, b)
#else
#define LARGER_OR_NONE(a, b) ({ __auto_type a_ = (a); __auto_type b_ = (b); a_ > b_ ? a_ : (b_ >= a_ ? b_ : a_ + b_); })
#endif

#if defined(__aarch64__) || defined(_M_ARM64)
#define MANY_REGISTERS 1        // 32 instead of 16
#else
#define MANY_REGISTERS 0
#endif

#define JOIN_(a, b) a##b
#define JOIN(a, b) JOIN_(a, b)
