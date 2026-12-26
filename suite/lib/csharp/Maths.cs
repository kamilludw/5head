namespace FiveHead;

/// <summary>Plain series, so that every language returns the same bits. Good to about 1e-14.</summary>
public static class Maths
{
    private const double Ln2 = 0.6931471805599453;
    private const double Pi = 3.141592653589793;

    public static double Sin(double x)
    {
        var r = x - 2 * Pi * Math.Floor(x / (2 * Pi) + 0.5);
        if (r > Pi / 2) r = Pi - r;
        else if (r < -Pi / 2) r = -Pi - r;
        var r2 = r * r;
        var sum = 1.0;
        for (var n = 20.0; n >= 2; n -= 2) sum = 1 - r2 / (n * (n + 1)) * sum;
        return r * sum;
    }

    public static double Cos(double x) => Sin(x + Pi / 2);

    public static double Exp(double x)
    {
        var k = Math.Floor(x / Ln2 + 0.5);
        var r = x - k * Ln2;
        var sum = 1.0;
        for (var n = 14.0; n >= 1; n--) sum = 1 + r / n * sum;
        for (var i = 0.0; i < k; i++) sum *= 2;
        for (var i = 0.0; i > k; i--) sum /= 2;
        return sum;
    }

    /// <summary>For x > 0.</summary>
    public static double Ln(double x)
    {
        var k = 0.0;
        var m = x;
        while (m > 1.5)
        {
            m /= 2;
            k++;
        }
        while (m < 0.75)
        {
            m *= 2;
            k--;
        }
        var z = (m - 1) / (m + 1);
        var z2 = z * z;
        var sum = 0.0;
        for (var n = 25.0; n >= 1; n -= 2) sum = 1 / n + z2 * sum;
        return 2 * z * sum + k * Ln2;
    }
}
