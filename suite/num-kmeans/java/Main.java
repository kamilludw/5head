import java.util.ArrayList;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int DIMENSIONS = 8;
static final int POINTS = 60_000;
static final int CENTRES = 24;
static final int CLUSTERS = 16;
static final int STEPS = 10;

record Assignment(double total, int changes) {}

/** Point p has the coordinates p * DIMENSIONS up to (p + 1) * DIMENSIONS. Centroids are stored in the same way. */
static double[] makePoints() {
    var rng = new Rng(1);
    var centres = new double[CENTRES * DIMENSIONS];
    for (int n = 0; n < centres.length; n++) centres[n] = rng.nextFloat() * 10;
    var points = new double[POINTS * DIMENSIONS];
    for (int p = 0; p < POINTS; p++) {
        int centre = rng.below(CENTRES);
        for (int d = 0; d < DIMENSIONS; d++) {
            double noise = (rng.nextFloat() + rng.nextFloat() + rng.nextFloat() - 1.5) * 2;
            points[p * DIMENSIONS + d] = centres[centre * DIMENSIONS + d] + noise;
        }
    }
    return points;
}

static double[] chooseStart(Rng rng, double[] points) {
    var chosen = new ArrayList<Integer>();
    while (chosen.size() < CLUSTERS) {
        int p = rng.below(POINTS);
        if (!chosen.contains(p)) chosen.add(p);
    }
    var centroids = new double[CLUSTERS * DIMENSIONS];
    for (int c = 0; c < CLUSTERS; c++) System.arraycopy(points, chosen.get(c) * DIMENSIONS, centroids, c * DIMENSIONS, DIMENSIONS);
    return centroids;
}

static double squaredDistance(double[] points, int p, double[] centroids, int c) {
    double sum = 0;
    for (int d = 0; d < DIMENSIONS; d++) {
        double delta = points[p * DIMENSIONS + d] - centroids[c * DIMENSIONS + d];
        sum += delta * delta;
    }
    return sum;
}

/** Updates the cluster of every point. */
static Assignment assign(double[] points, double[] centroids, int[] clusters) {
    double total = 0;
    int changes = 0;
    for (int p = 0; p < clusters.length; p++) {
        int nearest = 0;
        double least = Double.POSITIVE_INFINITY;
        for (int c = 0; c < CLUSTERS; c++) {
            double distance = squaredDistance(points, p, centroids, c);
            if (distance >= least) continue;
            least = distance;
            nearest = c;
        }
        total += least;
        if (clusters[p] == nearest) continue;
        clusters[p] = nearest;
        changes++;
    }
    return new Assignment(total, changes);
}

/** Returns the number of points in each cluster. */
static int[] moveCentroids(double[] points, int[] clusters, double[] centroids) {
    var sums = new double[CLUSTERS * DIMENSIONS];
    var counts = new int[CLUSTERS];
    for (int p = 0; p < clusters.length; p++) {
        int c = clusters[p];
        counts[c]++;
        for (int d = 0; d < DIMENSIONS; d++) sums[c * DIMENSIONS + d] += points[p * DIMENSIONS + d];
    }
    for (int c = 0; c < CLUSTERS; c++) {
        if (counts[c] == 0) continue;
        for (int d = 0; d < DIMENSIONS; d++) centroids[c * DIMENSIONS + d] = sums[c * DIMENSIONS + d] / counts[c];
    }
    return counts;
}

void main(String[] args) {
    var points = makePoints();

    Bench.run(args, i -> {
        var hash = new Hash();
        var centroids = chooseStart(new Rng(i), points);
        var clusters = new int[POINTS];
        var counts = new int[CLUSTERS];
        for (int step = 0; step < STEPS; step++) {
            var assignment = assign(points, centroids, clusters);
            counts = moveCentroids(points, clusters, centroids);
            hash.addFloat(assignment.total());
            hash.add(assignment.changes());
        }
        for (double x : centroids) hash.addFloat(x);
        for (int count : counts) hash.add(count);
        for (int cluster : clusters) hash.add(cluster);
        return hash.value();
    });
}
