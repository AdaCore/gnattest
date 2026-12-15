#if !defined(CALC_H) || !defined(ENABLE_ADD)
#error Missing C compiler switches from prj.gpr
#endif

int add(int lhs, int rhs) {
    return lhs + rhs;
}
