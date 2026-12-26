import java.util.Arrays;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Rng;

static final int SIGNAL_SIZE = 65_536;
static final int MATRIX_SIZE = 256;
static final int BLOCK = 64;

static final class Fft {
    private final int size;
    private final double[] cosines;
    private final double[] sines;

    /** @param size a power of two */
    Fft(int size) {
        this.size = size;
        var angles = IntStream.range(0, size / 2).mapToDouble(k -> Math.TAU * k / size).toArray();
        cosines = Arrays.stream(angles).map(Maths::cos).toArray();
        sines = Arrays.stream(angles).map(Maths::sin).toArray();
    }

    void forward(double[] re, double[] im) {
        transform(re, im, -1);
    }

    void inverse(double[] re, double[] im) {
        transform(re, im, 1);
        for (int k = 0; k < size; k++) {
            re[k] /= size;
            im[k] /= size;
        }
    }

    private void transform(double[] re, double[] im, double sign) {
        reverseBits(re);
        reverseBits(im);
        for (int half = 1; half < size; half *= 2) {
            int stride = size / (2 * half);
            for (int start = 0; start < size; start += 2 * half) {
                for (int k = 0; k < half; k++) {
                    double wr = cosines[k * stride];
                    double wi = sign * sines[k * stride];
                    int a = start + k;
                    int b = a + half;
                    double tr = wr * re[b] - wi * im[b];
                    double ti = wr * im[b] + wi * re[b];
                    re[b] = re[a] - tr;
                    im[b] = im[a] - ti;
                    re[a] += tr;
                    im[a] += ti;
                }
            }
        }
    }

    /** Moves every element to the index with its bits in reverse order. */
    private static void reverseBits(double[] values) {
        int j = 0;
        for (int i = 1; i < values.length; i++) {
            int bit = values.length >> 1;
            while ((j & bit) != 0) {
                j ^= bit;
                bit >>= 1;
            }
            j |= bit;
            if (i < j) {
                double moved = values[i];
                values[i] = values[j];
                values[j] = moved;
            }
        }
    }
}

static void lowPass(Fft fft, double[] re, int cutoff) {
    var im = new double[re.length];
    fft.forward(re, im);
    Arrays.fill(re, cutoff + 1, re.length - cutoff, 0);
    Arrays.fill(im, cutoff + 1, im.length - cutoff, 0);
    fft.inverse(re, im);
}

/** The product of two n x n matrices, stored row by row. */
static double[] multiply(double[] a, double[] b, int n) {
    var c = new double[n * n];
    for (int blockI = 0; blockI < n; blockI += BLOCK) {
        for (int blockK = 0; blockK < n; blockK += BLOCK) {
            for (int blockJ = 0; blockJ < n; blockJ += BLOCK) {
                for (int i = blockI; i < blockI + BLOCK; i++) {
                    for (int k = blockK; k < blockK + BLOCK; k++) {
                        double factor = a[i * n + k];
                        for (int j = blockJ; j < blockJ + BLOCK; j++) c[i * n + j] += factor * b[k * n + j];
                    }
                }
            }
        }
    }
    return c;
}

static double[] noise(Rng rng, int length) {
    var values = new double[length];
    for (int n = 0; n < length; n++) values[n] = rng.nextFloat() - 0.5;
    return values;
}

void main(String[] args) {
    var fft = new Fft(SIGNAL_SIZE);

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        for (int n = 0; n < 3; n++) {
            var signal = noise(rng, SIGNAL_SIZE);
            lowPass(fft, signal, 1 + rng.below(SIGNAL_SIZE / 2 - 1));
            for (double x : signal) hash.addFloat(x);
        }
        var a = noise(rng, MATRIX_SIZE * MATRIX_SIZE);
        var b = noise(rng, MATRIX_SIZE * MATRIX_SIZE);
        for (double x : multiply(a, b, MATRIX_SIZE)) hash.addFloat(x);
        return hash.value();
    });
}
