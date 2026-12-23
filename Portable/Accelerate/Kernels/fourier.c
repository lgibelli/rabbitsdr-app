#include "vectors.h"

#define T float
#define V float4
#define LOAD load_f
#define STORE store_f
#define END
#include "fourier.inc.h"
#undef T
#undef V
#undef LOAD
#undef STORE
#undef END

#define T double
#define V double4
#define LOAD load_d
#define STORE store_d
#define END d
#include "fourier.inc.h"
