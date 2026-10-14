#include "calc.h"

int declared_elsewhere(int x) {
    return x + 1;
}

/* Only defined by the switches of this file */
#ifdef EXTRA
int extra(void) { return 0; }
#endif

/* guarded */ #if 1
int after_comment(void) { return 1; }
#endif

#line 100 "renamed.c"
int after_line_directive(void) { return 2; }
