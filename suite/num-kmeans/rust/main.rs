use lib::{Hash, Rng, run};

const DIMENSIONS: usize = 8;
const POINTS: usize = 60_000;
const CENTRES: usize = 24;
const CLUSTERS: usize = 16;
const STEPS: usize = 10;

/// The points in a flat array, each as a view of its coordinates. Centroids are stored in the same way.
fn each(points: &[f64]) -> &[[f64; DIMENSIONS]] {
    points.as_chunks().0
}

fn each_mut(points: &mut [f64]) -> &mut [[f64; DIMENSIONS]] {
    points.as_chunks_mut().0
}

fn make_points() -> Vec<f64> {
    let mut rng = Rng::new(1);
    let centres: Vec<f64> = (0..CENTRES * DIMENSIONS).map(|_| rng.float() * 10.0).collect();
    let mut points = Vec::with_capacity(POINTS * DIMENSIONS);
    for _ in 0..POINTS {
        let centre = each(&centres)[rng.below(CENTRES as u32) as usize];
        for x in centre {
            let noise = (rng.float() + rng.float() + rng.float() - 1.5) * 2.0;
            points.push(x + noise);
        }
    }
    points
}

fn choose_start(rng: &mut Rng, points: &[f64]) -> Vec<f64> {
    let mut chosen = Vec::new();
    while chosen.len() < CLUSTERS {
        let p = rng.below(POINTS as u32) as usize;
        if !chosen.contains(&p) {
            chosen.push(p);
        }
    }
    chosen.into_iter().flat_map(|p| each(points)[p]).collect()
}

fn squared_distance(a: &[f64; DIMENSIONS], b: &[f64; DIMENSIONS]) -> f64 {
    let mut sum = 0.0;
    for (x, y) in a.iter().zip(b) {
        let delta = x - y;
        sum += delta * delta;
    }
    sum
}

/// Updates the cluster of every point; returns the sum of the squared distances and the number of changes.
fn assign(points: &[f64], centroids: &[f64], clusters: &mut [u32]) -> (f64, u32) {
    let mut total = 0.0;
    let mut changes = 0;
    for (point, cluster) in each(points).iter().zip(clusters) {
        let mut nearest = 0;
        let mut least = f64::INFINITY;
        for (c, centroid) in each(centroids).iter().enumerate() {
            let distance = squared_distance(point, centroid);
            if distance < least {
                least = distance;
                nearest = c as u32;
            }
        }
        total += least;
        if *cluster != nearest {
            *cluster = nearest;
            changes += 1;
        }
    }
    (total, changes)
}

/// Moves the centroids; returns the number of points in each cluster.
fn move_centroids(points: &[f64], clusters: &[u32], centroids: &mut [f64]) -> Vec<u32> {
    let mut sums = vec![0.0; CLUSTERS * DIMENSIONS];
    let mut counts = vec![0; CLUSTERS];
    for (point, &c) in each(points).iter().zip(clusters) {
        counts[c as usize] += 1;
        for (sum, x) in each_mut(&mut sums)[c as usize].iter_mut().zip(point) {
            *sum += x;
        }
    }
    for ((centroid, sum), &count) in each_mut(centroids).iter_mut().zip(each(&sums)).zip(&counts) {
        if count > 0 {
            *centroid = sum.map(|x| x / f64::from(count));
        }
    }
    counts
}

fn main() {
    let points = make_points();

    run(|i| {
        let mut hash = Hash::default();
        let mut centroids = choose_start(&mut Rng::new(i), &points);
        let mut clusters = vec![0; POINTS];
        let mut counts = Vec::new();
        for _ in 0..STEPS {
            let (total, changes) = assign(&points, &centroids, &mut clusters);
            counts = move_centroids(&points, &clusters, &mut centroids);
            hash.add_float(total);
            hash.add(changes);
        }
        for x in centroids {
            hash.add_float(x);
        }
        for count in counts {
            hash.add(count);
        }
        for cluster in clusters {
            hash.add(cluster);
        }
        hash.value()
    });
}
