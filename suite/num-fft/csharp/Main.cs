using FiveHead;

const int SignalSize = 65_536;
const int MatrixSize = 256;
const int Block = 64;

var fft = new Fft(SignalSize);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < 3; n++)
    {
        var signal = Noise(rng, SignalSize);
        LowPass(fft, signal, 1 + rng.Below(SignalSize / 2 - 1));
        foreach (var x in signal) hash.AddFloat(x);
    }
    var a = Noise(rng, MatrixSize * MatrixSize);
    var b = Noise(rng, MatrixSize * MatrixSize);
    foreach (var x in Multiply(a, b, MatrixSize)) hash.AddFloat(x);
    return hash.Value;
});

static double[] Noise(Rng rng, int length)
{
    var values = new double[length];
    for (var n = 0; n < length; n++) values[n] = rng.Float() - 0.5;
    return values;
}

static void LowPass(Fft fft, double[] re, int cutoff)
{
    var im = new double[re.Length];
    fft.Forward(re, im);
    var removed = (cutoff + 1)..(re.Length - cutoff);
    re.AsSpan(removed).Clear();
    im.AsSpan(removed).Clear();
    fft.Inverse(re, im);
}

// The product of two n x n matrices, stored row by row.
static double[] Multiply(double[] a, double[] b, int n)
{
    var c = new double[n * n];
    for (var blockI = 0; blockI < n; blockI += Block)
    {
        for (var blockK = 0; blockK < n; blockK += Block)
        {
            for (var blockJ = 0; blockJ < n; blockJ += Block)
            {
                for (var i = blockI; i < blockI + Block; i++)
                {
                    for (var k = blockK; k < blockK + Block; k++)
                    {
                        var factor = a[i * n + k];
                        for (var j = blockJ; j < blockJ + Block; j++) c[i * n + j] += factor * b[k * n + j];
                    }
                }
            }
        }
    }
    return c;
}

internal sealed class Fft
{
    private readonly int size;
    private readonly double[] cosines;
    private readonly double[] sines;

    /// <param name="size">A power of two.</param>
    public Fft(int size)
    {
        this.size = size;
        var angles = Enumerable.Range(0, size / 2).Select(k => Math.Tau * k / size).ToArray();
        cosines = Array.ConvertAll(angles, Maths.Cos);
        sines = Array.ConvertAll(angles, Maths.Sin);
    }

    public void Forward(double[] re, double[] im) => Transform(re, im, -1);

    public void Inverse(double[] re, double[] im)
    {
        Transform(re, im, 1);
        for (var k = 0; k < size; k++)
        {
            re[k] /= size;
            im[k] /= size;
        }
    }

    private void Transform(double[] re, double[] im, double sign)
    {
        ReverseBits(re);
        ReverseBits(im);
        for (var half = 1; half < size; half *= 2)
        {
            var stride = size / (2 * half);
            for (var start = 0; start < size; start += 2 * half)
            {
                for (var k = 0; k < half; k++)
                {
                    var wr = cosines[k * stride];
                    var wi = sign * sines[k * stride];
                    var a = start + k;
                    var b = a + half;
                    var tr = wr * re[b] - wi * im[b];
                    var ti = wr * im[b] + wi * re[b];
                    re[b] = re[a] - tr;
                    im[b] = im[a] - ti;
                    re[a] += tr;
                    im[a] += ti;
                }
            }
        }
    }

    /// <summary>Moves every element to the index with its bits in reverse order.</summary>
    private static void ReverseBits(double[] values)
    {
        var j = 0;
        for (var i = 1; i < values.Length; i++)
        {
            var bit = values.Length >> 1;
            while ((j & bit) != 0)
            {
                j ^= bit;
                bit >>= 1;
            }
            j |= bit;
            if (i < j) (values[i], values[j]) = (values[j], values[i]);
        }
    }
}
