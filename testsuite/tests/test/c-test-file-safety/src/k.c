int cnt (const int n);
int cnt (int n) { return n; }

static int helper (int);
int helper (int a) { return a; }

int other (int);
int use (void) { return helper (1) + other (2); }
int other (int b) { return b; }
