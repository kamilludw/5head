import java.util.stream.IntStream;

record Simulation(int paths, int steps, int yes, int no, int undecided, long meanMilli, int[] percentiles) {
    /** Random walks from the start price until they reach 0 or 100 or have taken all steps. The seed is unsigned. */
    static Simulation run(int start, int paths, int steps, int seed) {
        var histogram = new int[101];
        int s = seed ^ 0x9e3779b9;
        if (s == 0) s = 1;
        int yes = 0;
        int no = 0;

        for (int path = 0; path < paths; path++) {
            double p = start;
            int bucket = -1;
            for (int step = 0; step < steps; step++) {
                s ^= s << 13;
                s ^= s >>> 17;
                s ^= s << 5;
                p = p + (Integer.toUnsignedLong(s) / 4294967296.0 - 0.5) * 8;
                if (p <= 0) {
                    no++;
                    bucket = 0;
                    break;
                }
                if (p >= 100) {
                    yes++;
                    bucket = 100;
                    break;
                }
            }
            histogram[bucket == -1 ? (int) p : bucket]++;
        }

        long sum = 0;
        for (int i = 0; i < histogram.length; i++) sum += (long) i * histogram[i];
        var percentiles = IntStream.of(5, 25, 50, 75, 95).map(q -> percentile(histogram, (paths * q + 99) / 100)).toArray();
        return new Simulation(paths, steps, yes, no, paths - yes - no, 1000 * sum / paths, percentiles);
    }

    private static int percentile(int[] histogram, int rank) {
        int seen = 0;
        for (int i = 0; i < histogram.length; i++) {
            seen += histogram[i];
            if (seen >= rank) return i;
        }
        return 100;
    }
}
