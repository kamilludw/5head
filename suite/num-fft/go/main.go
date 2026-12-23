package main

import lib "fivehead/lib/go"

const (
	signalSize = 65_536
	matrixSize = 256
	block      = 64
)

type fft struct {
	size           int
	cosines, sines []float64
}

// newFFT needs a power of two.
func newFFT(size int) *fft {
	f := &fft{size, make([]float64, size/2), make([]float64, size/2)}
	for k := range size / 2 {
		angle := 6.283185307179586 * float64(k) / float64(size)
		f.cosines[k] = lib.Cos(angle)
		f.sines[k] = lib.Sin(angle)
	}
	return f
}

func (f *fft) forward(re, im []float64) { f.transform(re, im, -1) }

func (f *fft) inverse(re, im []float64) {
	f.transform(re, im, 1)
	for k := range re {
		re[k] /= float64(f.size)
		im[k] /= float64(f.size)
	}
}

func (f *fft) transform(re, im []float64, sign float64) {
	n := f.size
	reverseBits(re)
	reverseBits(im)
	for half := 1; half < n; half *= 2 {
		stride := n / (2 * half)
		for start := 0; start < n; start += 2 * half {
			for k := range half {
				wr := f.cosines[k*stride]
				wi := sign * f.sines[k*stride]
				a := start + k
				b := a + half
				tr := float64(wr*re[b]) - float64(wi*im[b])
				ti := float64(wr*im[b]) + float64(wi*re[b])
				re[b] = re[a] - tr
				im[b] = im[a] - ti
				re[a] += tr
				im[a] += ti
			}
		}
	}
}

// reverseBits moves every element to the index with its bits in reverse order.
func reverseBits(values []float64) {
	n := len(values)
	j := 0
	for i := 1; i < n; i++ {
		bit := n >> 1
		for j&bit != 0 {
			j ^= bit
			bit >>= 1
		}
		j |= bit
		if i < j {
			values[i], values[j] = values[j], values[i]
		}
	}
}

func lowPass(f *fft, re []float64, cutoff int) {
	im := make([]float64, len(re))
	f.forward(re, im)
	for k := cutoff + 1; k < len(re)-cutoff; k++ {
		re[k] = 0
		im[k] = 0
	}
	f.inverse(re, im)
}

// multiply returns the product of two n x n matrices, stored row by row.
func multiply(a, b []float64, n int) []float64 {
	c := make([]float64, n*n)
	for blockI := 0; blockI < n; blockI += block {
		for blockK := 0; blockK < n; blockK += block {
			for blockJ := 0; blockJ < n; blockJ += block {
				for i := blockI; i < blockI+block; i++ {
					for k := blockK; k < blockK+block; k++ {
						factor := a[i*n+k]
						for j := blockJ; j < blockJ+block; j++ {
							c[i*n+j] += float64(factor * b[k*n+j])
						}
					}
				}
			}
		}
	}
	return c
}

func noise(rng *lib.Rng, length int) []float64 {
	values := make([]float64, length)
	for i := range values {
		values[i] = rng.Float() - 0.5
	}
	return values
}

func main() {
	f := newFFT(signalSize)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		for range 3 {
			signal := noise(rng, signalSize)
			lowPass(f, signal, 1+rng.Below(signalSize/2-1))
			for _, x := range signal {
				hash.AddFloat(x)
			}
		}
		a := noise(rng, matrixSize*matrixSize)
		b := noise(rng, matrixSize*matrixSize)
		for _, x := range multiply(a, b, matrixSize) {
			hash.AddFloat(x)
		}
		return hash.Value()
	})
}
