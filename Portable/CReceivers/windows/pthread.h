// The few functions of POSIX threads that the receivers' code calls, on Windows' own threads. Only the package's C code on
// Windows sees this file. The names are the usual ones, because libairspyhf calls them.
#pragma once
#include <windows.h>
#include <process.h>
#include <stdlib.h>

typedef HANDLE pthread_t;
typedef SRWLOCK pthread_mutex_t;
typedef CONDITION_VARIABLE pthread_cond_t;
typedef int pthread_attr_t;
#define PTHREAD_MUTEX_INITIALIZER SRWLOCK_INIT
#define PTHREAD_CREATE_JOINABLE 0

// Nobody here asks for anything but the defaults, so the attributes are ignored.
static inline int pthread_attr_init(pthread_attr_t *a) { *a = 0; return 0; }
static inline int pthread_attr_destroy(pthread_attr_t *a) { (void)a; return 0; }
static inline int pthread_attr_setdetachstate(pthread_attr_t *a, int state) { *a = state; return 0; }

static inline int pthread_mutex_init(pthread_mutex_t *m, const void *attributes) { (void)attributes; InitializeSRWLock(m); return 0; }
static inline int pthread_mutex_destroy(pthread_mutex_t *m) { (void)m; return 0; }
static inline int pthread_mutex_lock(pthread_mutex_t *m) { AcquireSRWLockExclusive(m); return 0; }
static inline int pthread_mutex_unlock(pthread_mutex_t *m) { ReleaseSRWLockExclusive(m); return 0; }

static inline int pthread_cond_init(pthread_cond_t *c, const void *attributes) { (void)attributes; InitializeConditionVariable(c); return 0; }
static inline int pthread_cond_destroy(pthread_cond_t *c) { (void)c; return 0; }
static inline int pthread_cond_signal(pthread_cond_t *c) { WakeConditionVariable(c); return 0; }
static inline int pthread_cond_broadcast(pthread_cond_t *c) { WakeAllConditionVariable(c); return 0; }
static inline int pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m) { return SleepConditionVariableSRW(c, m, INFINITE, 0) ? 0 : 1; }

struct pthread_start { void *(*work)(void *); void *context; };
static unsigned __stdcall pthread_begin(void *start) {
    struct pthread_start s = *(struct pthread_start *)start;
    free(start);
    s.work(s.context);
    return 0;
}
static inline int pthread_create(pthread_t *t, const pthread_attr_t *a, void *(*work)(void *), void *context) {
    (void)a;
    struct pthread_start *s = (struct pthread_start *)malloc(sizeof *s);
    if (!s) return 1;
    s->work = work; s->context = context;
    *t = (HANDLE)_beginthreadex(NULL, 0, pthread_begin, s, 0, NULL);
    if (*t) return 0;
    free(s);
    return 1;
}
/// What the thread returned isn't kept, as nobody asks for it.
static inline int pthread_join(pthread_t t, void **result) {
    if (result) *result = NULL;
    WaitForSingleObject(t, INFINITE);
    return CloseHandle(t) ? 0 : 1;
}
static inline void pthread_exit(void *result) { (void)result; _endthreadex(0); }
