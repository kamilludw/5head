import java.util.List;

final class Distances {
    private final int size;
    private final int[] metres;

    Distances(List<Stop> stops) {
        size = stops.size();
        metres = new int[size * size];
        int at = 0;
        for (var from : stops) {
            for (var to : stops) {
                double dx = from.x() - to.x();
                double dy = from.y() - to.y();
                metres[at++] = (int) Math.floor(Math.sqrt(dx * dx + dy * dy) + 0.5);
            }
        }
    }

    int size() {
        return size;
    }

    int between(int a, int b) {
        return metres[a * size + b];
    }
}
