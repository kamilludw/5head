import java.util.ArrayList;
import java.util.List;
import java.util.stream.Collectors;
import java.util.stream.IntStream;
import lib.Rng;

/** Sorts the best first: the heaviest, then the lowest id. */
record Name(int id, String text, int weight) implements Comparable<Name> {
    private static final List<String> SYLLABLES = List.of(
            "an", "bel", "cor", "dra", "el", "fim", "gor", "hal", "in", "jas", "kel", "lor",
            "mi", "nor", "ost", "pra", "quil", "ros", "sta", "tor", "um", "vel", "wes", "zan");

    static List<Name> drawMany(Rng rng, int firstId, int count) {
        var names = new ArrayList<Name>(count);
        for (int n = 0; n < count; n++) names.add(draw(rng, firstId + n));
        return names;
    }

    private static Name draw(Rng rng, int id) {
        String text = IntStream.range(0, 3 + rng.below(2)).mapToObj(_ -> SYLLABLES.get(rng.below(SYLLABLES.size()))).collect(Collectors.joining());
        if (rng.below(4) != 0) text += " " + (1 + rng.below(99));
        double u = rng.nextFloat();
        return new Name(id, text, (int) (u * u * u * 1_000_000));
    }

    @Override
    public int compareTo(Name other) {
        return weight != other.weight ? Integer.compare(other.weight, weight) : Integer.compare(id, other.id);
    }

    boolean isBetterThan(Name other) {
        return compareTo(other) < 0;
    }
}
