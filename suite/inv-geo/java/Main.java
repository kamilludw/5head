import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int POOL_SIZE = 100_000;
static final int SEARCHES = 4000;

static final double MIN_LAT = 36;
static final double MIN_LON = -10;
static final double CELL_DEGREES = 0.05;
static final int ROWS = 600;
static final int COLUMNS = 800;

static final double EARTH_KM = 6371.0088;
static final double RADIAN = 0.017453292519943295;

/** A place on the unit sphere. */
record Position(double x, double y, double z) {
    static Position at(double lat, double lon) {
        double cosLat = Maths.cos(lat * RADIAN);
        return new Position(cosLat * Maths.cos(lon * RADIAN), cosLat * Maths.sin(lon * RADIAN), Maths.sin(lat * RADIAN));
    }

    /** The squared chord; all distances here are, until they are shown. */
    double distanceTo(Position other) {
        double dx = x - other.x;
        double dy = y - other.y;
        double dz = z - other.z;
        return dx * dx + dy * dy + dz * dz;
    }
}

record Point(Position position, int id, double lat, double lon, int floorCents, int impressions) {
    static Point of(Screen s) {
        return new Point(Position.at(s.lat(), s.lon()), s.id(), s.lat(), s.lon(), s.floorCents(), s.weeklyImpressions());
    }
}

record Centre(Position position, int row, int column, double cosLat) {
    static Centre at(double lat, double lon) {
        return new Centre(Position.at(lat, lon), rowOf(lat), columnOf(lon), Maths.cos(lat * RADIAN));
    }

    static Centre draw(Rng rng, List<Point> points) {
        if (rng.below(8) == 0) return at(MIN_LAT + rng.nextFloat() * 30, MIN_LON + rng.nextFloat() * 40);
        var near = points.get(rng.below(POOL_SIZE));
        return at(near.lat() + (rng.nextFloat() - 0.5) * 0.1, near.lon() + (rng.nextFloat() - 0.5) * 0.1);
    }

    /** The least distance of any point in this ring or a later one. */
    double ringDistance(int ring) {
        if (ring < 2) return 0;
        double chord = cosLat * Maths.sin((ring - 1) * CELL_DEGREES * RADIAN);
        return chord * chord;
    }
}

record Hit(Point point, double distance) {
    boolean isNearerThan(Hit other) {
        return distance < other.distance || (distance == other.distance && point.id() < other.point.id());
    }
}

static int rowOf(double lat) {
    return (int) Math.floor((lat - MIN_LAT) / CELL_DEGREES);
}

static int columnOf(double lon) {
    return (int) Math.floor((lon - MIN_LON) / CELL_DEGREES);
}

static double fromKm(double km) {
    double chord = 2 * Maths.sin(km / (2 * EARTH_KM));
    return chord * chord;
}

static double toKm(double distance) {
    double half = Math.sqrt(distance) / 2;
    double square = half * half;
    return 2 * EARTH_KM * half * (1 + square * (1.0 / 6 + square * (3.0 / 40)));
}

/** Cell {@code c} holds the points from {@code starts[c]} up to {@code starts[c + 1]}. */
record Grid(int[] starts, Point[] points) {
    static Grid of(List<Point> points) {
        var starts = new int[ROWS * COLUMNS + 1];
        var cells = new int[points.size()];
        for (int i = 0; i < cells.length; i++) {
            var point = points.get(i);
            cells[i] = rowOf(point.lat()) * COLUMNS + columnOf(point.lon());
            starts[cells[i]]++;
        }
        // Counts become ends; filling from the back then turns the ends into starts.
        for (int cell = 1; cell < starts.length; cell++) starts[cell] += starts[cell - 1];
        var sorted = new Point[cells.length];
        for (int i = cells.length - 1; i >= 0; i--) sorted[--starts[cells[i]]] = points.get(i);
        return new Grid(starts, sorted);
    }

    List<Hit> within(Centre centre, double km) {
        double limit = fromKm(km);
        var hits = new ArrayList<Hit>();
        for (int ring = 0; ring < COLUMNS && centre.ringDistance(ring) <= limit; ring++) {
            visitRing(centre, ring, point -> {
                double distance = centre.position().distanceTo(point.position());
                if (distance <= limit) hits.add(new Hit(point, distance));
            });
        }
        return hits;
    }

    /** The nearest first. */
    List<Hit> nearest(Centre centre, int k) {
        var hits = new ArrayList<Hit>();
        for (int ring = 0; ring < COLUMNS && centre.ringDistance(ring) <= limit(hits, k); ring++) {
            visitRing(centre, ring, point -> {
                double distance = centre.position().distanceTo(point.position());
                if (distance <= limit(hits, k)) insert(hits, new Hit(point, distance), k);
            });
        }
        return hits;
    }

    /** How near a point must be to become one of the {@code k} nearest. */
    private static double limit(List<Hit> hits, int k) {
        return hits.size() < k ? Double.POSITIVE_INFINITY : hits.get(k - 1).distance();
    }

    /** Keeps {@code hits} sorted and no longer than {@code k}. */
    private static void insert(List<Hit> hits, Hit hit, int k) {
        int at = hits.size();
        while (at > 0 && hit.isNearerThan(hits.get(at - 1))) at--;
        hits.add(at, hit);
        if (hits.size() > k) hits.removeLast();
    }

    private void visitRing(Centre centre, int ring, Consumer<Point> visit) {
        int top = centre.row() - ring;
        int bottom = centre.row() + ring;
        int left = centre.column() - ring;
        int right = centre.column() + ring;
        for (int row = Math.max(top, 0); row <= Math.min(bottom, ROWS - 1); row++) {
            if (row == top || row == bottom) {
                visitCells(row, Math.max(left, 0), Math.min(right, COLUMNS - 1), visit);
                continue;
            }
            if (left >= 0) visitCells(row, left, left, visit);
            if (right < COLUMNS) visitCells(row, right, right, visit);
        }
    }

    private void visitCells(int row, int first, int last, Consumer<Point> visit) {
        int to = starts[row * COLUMNS + last + 1];
        for (int i = starts[row * COLUMNS + first]; i < to; i++) visit.accept(points[i]);
    }
}

void main(String[] args) {
    var points = Pool.make(POOL_SIZE, 3).stream().map(Point::of).toList();

    Bench.run(args, i -> {
        var rng = new Rng(i);
        int maxFloor = 800 + rng.below(1200);
        var grid = Grid.of(points.stream().filter(point -> point.floorCents() <= maxFloor).toList());
        var hash = new Hash();
        for (int n = 0; n < SEARCHES; n++) {
            var centre = Centre.draw(rng, points);
            double km = 0.5 + rng.nextFloat() * 4.5;
            int k = 5 + rng.below(16);

            var around = grid.within(centre, km);
            long impressions = 0;
            double totalKm = 0;
            for (var hit : around) {
                impressions += hit.point().impressions();
                totalKm += toKm(hit.distance());
            }
            hash.add(around.size());
            hash.add((int) impressions);
            hash.addFloat(totalKm);
            for (var hit : grid.nearest(centre, k)) {
                hash.add(hit.point().id());
                hash.addFloat(toKm(hit.distance()));
            }
        }
        return hash.value();
    });
}
