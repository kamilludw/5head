import java.time.Duration;

/** Ten failures in a row open it for a second. */
final class Breaker {
    private static final int FAILURES_TO_OPEN = 10;
    private static final long OPEN_FOR = Duration.ofSeconds(1).toNanos();

    private int failures;
    private long openedAt;

    /** Takes and compares times of {@link System#nanoTime}, whose origin is arbitrary. */
    synchronized boolean allows(long now) {
        return failures < FAILURES_TO_OPEN || now - openedAt >= OPEN_FOR;
    }

    synchronized void record(boolean succeeded, long now) {
        failures = succeeded ? 0 : failures + 1;
        if (failures >= FAILURES_TO_OPEN) openedAt = now;
    }
}
