// One term an invocation, one partial sum a workgroup.
shared double terms[64];

void sumInto(uint i, double term) {
    terms[gl_LocalInvocationIndex] = term;
    barrier();
    if (gl_LocalInvocationIndex == 0u) {
        double s = 0.0lf;
        for (int k = 0; k < 64; k++) {
            s += terms[k];
        }
        partial[gl_WorkGroupID.x] = s;
    }
}
