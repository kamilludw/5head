# num-fft

Loops over flat arrays of doubles: a low-pass filter by fast Fourier transform, and a matrix product.

- Setup: twiddle factors `cos(2πk/n)` and `sin(2πk/n)` for `k < n/2` from the lib, `n = 65,536`.
- One iteration takes three signals and one matrix product from `Rng(i)`.
- Signal: real parts `float() - 0.5`, imaginary parts 0, then `cutoff = 1 + below(n/2 - 1)`. Forward transform, zero every bin `k` with `min(k, n - k) > cutoff`, inverse transform (divided by `n`).
- Transform: iterative radix-2, in place, bit reversal first, on separate arrays for real and imaginary parts.
- Matrices: `a` then `b`, 256 x 256, row by row, elements `float() - 0.5`. `c = a * b` in blocks of 64, with the loops in the order `i, k, j` over blocks and again inside a block.
- Hash: the real parts of each filtered signal, then `c`.
