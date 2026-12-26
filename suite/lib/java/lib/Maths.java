package lib;

/** Plain series, so that every language returns the same bits. Good to about 1e-14. */
public final class Maths {
    private static final double LN2 = 0.6931471805599453;
    private static final double PI = 3.141592653589793;

    private Maths() {}

    public static double sin(double x) {
        double r = x - 2 * PI * Math.floor(x / (2 * PI) + 0.5);
        if (r > PI / 2) r = PI - r;
        else if (r < -PI / 2) r = -PI - r;
        double r2 = r * r;
        double sum = 1;
        for (double n = 20; n >= 2; n -= 2) sum = 1 - r2 / (n * (n + 1)) * sum;
        return r * sum;
    }

    public static double cos(double x) {
        return sin(x + PI / 2);
    }

    public static double exp(double x) {
        double k = Math.floor(x / LN2 + 0.5);
        double r = x - k * LN2;
        double sum = 1;
        for (double n = 14; n >= 1; n--) sum = 1 + r / n * sum;
        for (double i = 0; i < k; i++) sum *= 2;
        for (double i = 0; i > k; i--) sum /= 2;
        return sum;
    }

    /** For x > 0. */
    public static double ln(double x) {
        double k = 0;
        double m = x;
        while (m > 1.5) {
            m /= 2;
            k++;
        }
        while (m < 0.75) {
            m *= 2;
            k--;
        }
        double z = (m - 1) / (m + 1);
        double z2 = z * z;
        double sum = 0;
        for (double n = 25; n >= 1; n -= 2) sum = 1 / n + z2 * sum;
        return 2 * z * sum + k * LN2;
    }
}
