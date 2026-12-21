#if __has_include(<stdio.h>)
#error Unexpected implicit include directory
#endif

int isolated(void) { return 0; }
