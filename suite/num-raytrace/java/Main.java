import java.util.List;
import java.util.stream.Stream;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int WIDTH = 256;
static final int HEIGHT = 192;
static final int SPHERES = 40;
static final int LIGHTS = 2;
static final int REFLECTIONS = 3;

static final double NEAR = 1e-6;
static final double FAR = 1000;
static final double AMBIENT = 0.1;

static final Vector UP = new Vector(0, 1, 0);
static final Vector WHITE = new Vector(1, 1, 1);
static final Vector HORIZON = new Vector(0.8, 0.85, 0.9);
static final Vector ZENITH = new Vector(0.25, 0.45, 0.8);
static final Material LIGHT_SQUARE = new Material(new Vector(0.9, 0.9, 0.85), 0.2);
static final Material DARK_SQUARE = new Material(new Vector(0.15, 0.2, 0.25), 0.2);

record Vector(double x, double y, double z) {
    Vector plus(Vector v) {
        return new Vector(x + v.x, y + v.y, z + v.z);
    }

    Vector minus(Vector v) {
        return new Vector(x - v.x, y - v.y, z - v.z);
    }

    Vector times(double k) {
        return new Vector(x * k, y * k, z * k);
    }

    double dot(Vector v) {
        return x * v.x + y * v.y + z * v.z;
    }

    double length() {
        return Math.sqrt(dot(this));
    }

    Vector unit() {
        return times(1 / length());
    }
}

record Material(Vector colour, double reflects) {}

record Sphere(Vector centre, double radius, Material material) {
    static Sphere draw(Rng rng) {
        // Arguments are evaluated from left to right, which is the order of the draws.
        double radius = 0.3 + rng.nextFloat() * 0.9;
        return new Sphere(
                new Vector(rng.nextFloat() * 16 - 8, radius + rng.nextFloat() * 2, rng.nextFloat() * 16 - 4), radius,
                new Material(
                        new Vector(0.2 + rng.nextFloat() * 0.8, 0.2 + rng.nextFloat() * 0.8, 0.2 + rng.nextFloat() * 0.8),
                        rng.below(3) == 0 ? 0.7 : 0.1));
    }
}

record Light(Vector position, double brightness) {
    static Light draw(Rng rng) {
        return new Light(
                new Vector(rng.nextFloat() * 20 - 10, 6 + rng.nextFloat() * 6, rng.nextFloat() * 10 - 10),
                0.4 + rng.nextFloat() * 0.3);
    }
}

record Hit(Vector point, Vector normal, Material material) {}

record Ray(Vector origin, Vector direction) {
    Vector at(double distance) {
        return origin.plus(direction.times(distance));
    }

    /** Infinity if the ray misses. */
    double distanceTo(Sphere sphere) {
        var fromCentre = origin.minus(sphere.centre);
        double b = fromCentre.dot(direction);
        double c = fromCentre.dot(fromCentre) - sphere.radius * sphere.radius;
        double discriminant = b * b - c;
        if (discriminant < 0) return Double.POSITIVE_INFINITY;
        double root = Math.sqrt(discriminant);
        if (-b - root > NEAR) return -b - root;
        if (-b + root > NEAR) return -b + root;
        return Double.POSITIVE_INFINITY;
    }

    double distanceToFloor() {
        if (direction.y >= 0) return Double.POSITIVE_INFINITY;
        double distance = -origin.y / direction.y;
        return distance > NEAR ? distance : Double.POSITIVE_INFINITY;
    }
}

record Scene(Vector camera, List<Sphere> spheres, List<Light> lights) {
    static Scene draw(Rng rng) {
        return new Scene(
                new Vector(rng.nextFloat() * 4 - 2, 2.5, -9),
                Stream.generate(() -> Sphere.draw(rng)).limit(SPHERES).toList(),
                Stream.generate(() -> Light.draw(rng)).limit(LIGHTS).toList());
    }

    Vector trace(Ray ray, int reflections) {
        var hit = findHit(ray);
        if (hit == null) return skyColour(ray.direction);
        var reflected = ray.direction.minus(hit.normal.times(2 * ray.direction.dot(hit.normal)));
        var own = shade(hit, reflected);
        if (reflections == 0) return own;
        var seen = trace(new Ray(hit.point, reflected), reflections - 1);
        return own.times(1 - hit.material.reflects).plus(seen.times(hit.material.reflects));
    }

    /** Null if the ray meets nothing. */
    private Hit findHit(Ray ray) {
        double nearest = FAR;
        Sphere found = null;
        for (var sphere : spheres) {
            double distance = ray.distanceTo(sphere);
            if (distance >= nearest) continue;
            nearest = distance;
            found = sphere;
        }
        double toFloor = ray.distanceToFloor();
        if (toFloor < nearest) {
            var point = ray.at(toFloor);
            boolean isLight = ((long) (Math.floor(point.x) + Math.floor(point.z)) & 1) == 0;
            return new Hit(point, UP, isLight ? LIGHT_SQUARE : DARK_SQUARE);
        }
        if (found == null) return null;
        var point = ray.at(nearest);
        return new Hit(point, point.minus(found.centre).unit(), found.material);
    }

    /** The light that falls on the point and comes back to the eye without reflections. */
    private Vector shade(Hit hit, Vector reflected) {
        double diffuse = AMBIENT;
        double highlight = 0;
        for (var light : lights) {
            var toLight = light.position.minus(hit.point);
            double distance = toLight.length();
            var direction = toLight.times(1 / distance);
            double facing = hit.normal.dot(direction);
            if (facing <= 0 || isShadowed(new Ray(hit.point, direction), distance)) continue;
            diffuse += light.brightness * facing;
            double shine = Math.max(reflected.dot(direction), 0);
            for (int power = 1; power < 32; power *= 2) shine *= shine;
            highlight += light.brightness * shine;
        }
        return hit.material.colour.times(diffuse).plus(WHITE.times(highlight));
    }

    private boolean isShadowed(Ray ray, double distance) {
        for (var sphere : spheres) {
            if (ray.distanceTo(sphere) < distance) return true;
        }
        return false;
    }

    private static Vector skyColour(Vector direction) {
        double height = Math.max(direction.y, 0);
        return HORIZON.times(1 - height).plus(ZENITH.times(height));
    }
}

static Ray rayThrough(Vector camera, int column, int row) {
    double x = (2 * (column + 0.5) / WIDTH - 1) * 0.8;
    double y = (1 - 2 * (row + 0.5) / HEIGHT) * 0.6 - 0.15;
    return new Ray(camera, new Vector(x, y, 1).unit());
}

static int toByte(double channel) {
    return (int) Math.floor(Math.sqrt(Math.min(channel, 1)) * 255 + 0.5);
}

void main(String[] args) {
    Bench.run(args, i -> {
        var scene = Scene.draw(new Rng(i));
        var hash = new Hash();
        var total = new Vector(0, 0, 0);
        for (int row = 0; row < HEIGHT; row++) {
            for (int column = 0; column < WIDTH; column++) {
                var colour = scene.trace(rayThrough(scene.camera(), column, row), REFLECTIONS);
                total = total.plus(colour);
                hash.add(toByte(colour.x()) << 16 | toByte(colour.y()) << 8 | toByte(colour.z()));
            }
        }
        hash.addFloat(total.x());
        hash.addFloat(total.y());
        hash.addFloat(total.z());
        return hash.value();
    });
}
