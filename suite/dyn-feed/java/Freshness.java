import java.util.ArrayList;
import java.util.List;

/** Rejects expired data, and keeps what expired and when the rest will. */
final class Freshness {
    final int now;
    final List<String> stale = new ArrayList<>();
    int until;

    Freshness(int now) {
        this.now = now;
        until = (now / 3600 + 1) * 3600;
    }

    boolean accept(String feed, int expires) {
        if (expires <= now) {
            stale.add(feed);
            return false;
        }
        until = Math.min(until, expires);
        return true;
    }
}
