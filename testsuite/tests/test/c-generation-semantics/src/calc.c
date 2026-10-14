#include "calc.h"

/* Forward declaration + definition: must yield a single skeleton */
static int helper(int x);

int add(int lhs, int rhs) {
    return helper(lhs) + rhs;
}

static int helper(int x) {
    return x;
}
