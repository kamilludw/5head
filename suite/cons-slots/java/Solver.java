import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.Deque;
import java.util.List;
import java.util.function.Predicate;

/**
 * Backtracking with forward checking: every open slot keeps the set of creatives that may still go there.
 * Sets of creatives are bits of an integer.
 */
final class Solver {
    enum Outcome { SOLVED, INFEASIBLE, GAVE_UP }

    /** A slot's domain as it was before a change, to undo it. */
    private record Change(int slot, int domain) {}

    private static final int NODE_LIMIT = 2_000;
    private static final int OPEN = -1;

    private final List<Loop.Creative> creatives;
    private final List<Loop.Pin> pins;
    private int nodes;
    /** Creative in each slot, or {@code OPEN}. */
    private final int[] placed;
    private final int[] domains;
    private final int[] plays;
    private final Deque<Change> trail = new ArrayDeque<>();
    // For each creative, the creatives it keeps out of the next slot, of the next two, and of the whole loop.
    private final int[] sameCategory;
    private final int[] sameAdvertiser;
    private final int[] excluded;

    Solver(Loop loop) {
        creatives = loop.creatives();
        pins = loop.pins();
        placed = new int[loop.slotSeconds().length];
        Arrays.fill(placed, OPEN);
        domains = Arrays.stream(loop.slotSeconds()).map(seconds -> setOf(c -> c.fits(seconds) && loop.mayRun(c))).toArray();
        plays = new int[creatives.size()];
        sameCategory = creatives.stream().mapToInt(a -> setOf(b -> a.category() == b.category())).toArray();
        sameAdvertiser = creatives.stream().mapToInt(a -> setOf(b -> a.advertiser() == b.advertiser())).toArray();
        excluded = creatives.stream().mapToInt(a -> setOf(b -> loop.excludes(a, b))).toArray();
    }

    int nodes() {
        return nodes;
    }

    int[] placed() {
        return placed;
    }

    private int setOf(Predicate<Loop.Creative> test) {
        int set = 0;
        for (int c = 0; c < creatives.size(); c++) {
            if (test.test(creatives.get(c))) set |= 1 << c;
        }
        return set;
    }

    Outcome solve() {
        for (var pin : pins) {
            if ((domains[pin.slot()] >>> pin.creative() & 1) == 0 || !place(pin.slot(), pin.creative())) return Outcome.INFEASIBLE;
        }
        return meetsMinimums() ? search() : Outcome.INFEASIBLE;
    }

    private Outcome search() {
        int slot = tightestSlot();
        if (slot < 0) return Outcome.SOLVED;
        int domain = domains[slot];
        int owed = owedCreatives();
        for (int choices : new int[] {domain & owed, domain & ~owed}) {
            for (int rest = choices; rest != 0; rest &= rest - 1) {
                if (nodes == NODE_LIMIT) return Outcome.GAVE_UP;
                nodes++;
                int mark = trail.size();
                int creative = Integer.numberOfTrailingZeros(rest);
                if (place(slot, creative) && meetsMinimums()) {
                    var outcome = search();
                    if (outcome != Outcome.INFEASIBLE) return outcome;
                }
                undo(slot, creative, mark);
            }
        }
        return Outcome.INFEASIBLE;
    }

    /** The open slot with the fewest candidates, the first of equals; -1 if none is open. */
    private int tightestSlot() {
        int tightest = -1;
        int fewest = Integer.MAX_VALUE;
        for (int slot = 0; slot < placed.length; slot++) {
            if (placed[slot] != OPEN) continue;
            int candidates = Integer.bitCount(domains[slot]);
            if (candidates < fewest) {
                tightest = slot;
                fewest = candidates;
            }
        }
        return tightest;
    }

    private int owedCreatives() {
        int owed = 0;
        for (int c = 0; c < plays.length; c++) {
            if (plays[c] < creatives.get(c).least()) owed |= 1 << c;
        }
        return owed;
    }

    /** Fills a slot and narrows the open ones; false if one of them has no candidate left. */
    private boolean place(int slot, int creative) {
        placed[slot] = creative;
        plays[creative]++;
        int usedUp = plays[creative] == creatives.get(creative).most() ? 1 << creative : 0;
        for (int other = 0; other < placed.length; other++) {
            if (placed[other] != OPEN) continue;
            int apart = Math.abs(slot - other);
            int distance = Math.min(apart, placed.length - apart);
            int barred = usedUp | excluded[creative];
            if (distance == 1) barred |= sameCategory[creative];
            if (distance <= 2) barred |= sameAdvertiser[creative];
            int domain = domains[other];
            if ((domain & barred) == 0) continue;
            trail.push(new Change(other, domain));
            domains[other] = domain & ~barred;
            if (domains[other] == 0) return false;
        }
        return true;
    }

    private void undo(int slot, int creative, int mark) {
        while (trail.size() > mark) {
            var change = trail.pop();
            domains[change.slot()] = change.domain();
        }
        plays[creative]--;
        placed[slot] = OPEN;
    }

    /** Whether the open slots still have room for every play that is owed. */
    private boolean meetsMinimums() {
        int open = 0;
        for (int creative : placed) {
            if (creative == OPEN) open++;
        }
        int totalOwed = 0;
        for (int c = 0; c < plays.length; c++) {
            int owed = creatives.get(c).least() - plays[c];
            if (owed <= 0) continue;
            totalOwed += owed;
            int candidates = 0;
            for (int slot = 0; slot < placed.length; slot++) {
                if (placed[slot] == OPEN && (domains[slot] >>> c & 1) == 1) candidates++;
            }
            if (candidates < owed) return false;
        }
        return totalOwed <= open;
    }
}
