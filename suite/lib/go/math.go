package lib

import "math"

// Plain series, so that every language returns the same bits. Good to about 1e-14.
// The float64 conversions stop Go fusing multiply and add. The arguments need one too: once a call is
// inlined, Go would fuse a product passed in with the first add or subtract here.

const ln2 = 0.6931471805599453

func Sin(x float64) float64 {
	const pi = float64(3.141592653589793)
	x = float64(x)
	r := x - float64(2*pi*math.Floor(x/(2*pi)+0.5))
	if r > pi/2 {
		r = pi - r
	} else if r < -pi/2 {
		r = -pi - r
	}
	r2 := r * r
	sum := 1.0
	for n := 20.0; n >= 2; n -= 2 {
		sum = 1 - float64(r2/float64(n*(n+1))*sum)
	}
	return r * sum
}

func Cos(x float64) float64 {
	return Sin(float64(x) + 3.141592653589793/2)
}

func Exp(x float64) float64 {
	x = float64(x)
	k := math.Floor(x/ln2 + 0.5)
	r := x - float64(k*ln2)
	sum := 1.0
	for n := 14.0; n >= 1; n-- {
		sum = 1 + float64(r/n*sum)
	}
	for i := 0.0; i < k; i++ {
		sum *= 2
	}
	for i := 0.0; i > k; i-- {
		sum /= 2
	}
	return sum
}

// Ln is for x > 0.
func Ln(x float64) float64 {
	k := 0.0
	m := float64(x)
	for m > 1.5 {
		m /= 2
		k++
	}
	for m < 0.75 {
		m *= 2
		k--
	}
	z := (m - 1) / (m + 1)
	z2 := z * z
	sum := 0.0
	for n := 25.0; n >= 1; n -= 2 {
		sum = 1/n + float64(z2*sum)
	}
	return float64(2*z*sum) + float64(k*ln2)
}
