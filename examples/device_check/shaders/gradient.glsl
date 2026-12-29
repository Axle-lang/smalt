// What the five kernels of the conjugate gradient share: the scalars, and the reduction.
//
// The system is a grid of `side` x `side` unknowns, each tied to its four neighbours. A sum
// over all of them is taken in a fixed order — 64 terms a workgroup, then the workgroups one
// after the other — so that it is the same, bit for bit, every time.
struct Scalars {
    double rr;
    double alpha;
    double beta;
    double target;
    int    iterations;
    int    pad;
};
layout(push_constant) uniform Push { int side; };
