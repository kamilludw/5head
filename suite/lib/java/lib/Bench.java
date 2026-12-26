package lib;

import java.util.function.IntUnaryOperator;

/** What every suite project shares; see suite/CONTRACT.md. */
public final class Bench {
    private Bench() {}

    /** Times the iteration for as many rounds as the first argument says and prints the result as one JSON line. */
    public static void run(String[] args, IntUnaryOperator iteration) {
        int rounds = args.length > 0 ? Integer.parseInt(args[0]) : 10;
        var iterationsMs = new double[rounds];
        var checksum = new Hash();
        for (int i = 0; i < rounds; i++) {
            long start = System.nanoTime();
            int result = iteration.applyAsInt(i);
            iterationsMs[i] = (System.nanoTime() - start) / 1e6;
            checksum.add(result);
        }
        printResult(checksum.value(), iterationsMs);
    }

    public static void printResult(int checksum, double[] iterationsMs) {
        var line = new StringBuilder("{\"checksum\":\"%08x\",\"iterationsMs\":[".formatted(checksum));
        for (int i = 0; i < iterationsMs.length; i++) line.append(i == 0 ? "" : ",").append(iterationsMs[i]);
        System.out.println(line.append("]}"));
    }
}
