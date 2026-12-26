import java.util.EnumMap;
import java.util.Map;
import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Rng;

static final int SHAPES = 300_000;
static final int DRIFTS = 64;
static final int SAMPLES = 200_000;
static final double WORLD = 4000;
static final double WINDOW = 2000;

enum Kind { RECTANGLE, CIRCLE, ELLIPSE, TRIANGLE, RING, CAPSULE, ROUNDED_RECTANGLE, POLYGON }

record Bounds(double minX, double minY, double maxX, double maxY) {
    boolean overlaps(Bounds other) {
        return minX <= other.maxX && maxX >= other.minX && minY <= other.maxY && maxY >= other.minY;
    }
}

interface Shape {
    Kind kind();

    double area();

    Bounds bounds();

    boolean contains(double px, double py);

    void moveBy(double dx, double dy);
}

/** A shape with one point that says where it is; the rest is sizes. */
abstract static class PlacedShape implements Shape {
    protected double x;
    protected double y;

    PlacedShape(double x, double y) {
        this.x = x;
        this.y = y;
    }

    @Override
    public void moveBy(double dx, double dy) {
        x += dx;
        y += dy;
    }

    protected Bounds boundsAround(double radiusX, double radiusY) {
        return new Bounds(x - radiusX, y - radiusY, x + radiusX, y + radiusY);
    }
}

static final class Rectangle extends PlacedShape {
    private final double width;
    private final double height;

    Rectangle(double x, double y, double width, double height) {
        super(x, y);
        this.width = width;
        this.height = height;
    }

    @Override
    public Kind kind() {
        return Kind.RECTANGLE;
    }

    @Override
    public double area() {
        return width * height;
    }

    @Override
    public Bounds bounds() {
        return new Bounds(x, y, x + width, y + height);
    }

    @Override
    public boolean contains(double px, double py) {
        return px >= x && px <= x + width && py >= y && py <= y + height;
    }
}

static final class Circle extends PlacedShape {
    private final double radius;

    Circle(double x, double y, double radius) {
        super(x, y);
        this.radius = radius;
    }

    @Override
    public Kind kind() {
        return Kind.CIRCLE;
    }

    @Override
    public double area() {
        return Math.PI * radius * radius;
    }

    @Override
    public Bounds bounds() {
        return boundsAround(radius, radius);
    }

    @Override
    public boolean contains(double px, double py) {
        double dx = px - x;
        double dy = py - y;
        return dx * dx + dy * dy <= radius * radius;
    }
}

static final class Ellipse extends PlacedShape {
    private final double radiusX;
    private final double radiusY;

    Ellipse(double x, double y, double radiusX, double radiusY) {
        super(x, y);
        this.radiusX = radiusX;
        this.radiusY = radiusY;
    }

    @Override
    public Kind kind() {
        return Kind.ELLIPSE;
    }

    @Override
    public double area() {
        return Math.PI * radiusX * radiusY;
    }

    @Override
    public Bounds bounds() {
        return boundsAround(radiusX, radiusY);
    }

    @Override
    public boolean contains(double px, double py) {
        double dx = (px - x) / radiusX;
        double dy = (py - y) / radiusY;
        return dx * dx + dy * dy <= 1;
    }
}

static final class Ring extends PlacedShape {
    private final double outer;
    private final double inner;

    Ring(double x, double y, double outer, double inner) {
        super(x, y);
        this.outer = outer;
        this.inner = inner;
    }

    @Override
    public Kind kind() {
        return Kind.RING;
    }

    @Override
    public double area() {
        return Math.PI * (outer * outer - inner * inner);
    }

    @Override
    public Bounds bounds() {
        return boundsAround(outer, outer);
    }

    @Override
    public boolean contains(double px, double py) {
        double dx = px - x;
        double dy = py - y;
        double square = dx * dx + dy * dy;
        return square <= outer * outer && square >= inner * inner;
    }
}

static final class Capsule extends PlacedShape {
    /** From one end of the segment to the other; never negative. */
    private final double alongX;
    private final double alongY;
    private final double radius;

    Capsule(double x, double y, double alongX, double alongY, double radius) {
        super(x, y);
        this.alongX = alongX;
        this.alongY = alongY;
        this.radius = radius;
    }

    @Override
    public Kind kind() {
        return Kind.CAPSULE;
    }

    @Override
    public double area() {
        double length = Math.sqrt(alongX * alongX + alongY * alongY);
        return Math.PI * radius * radius + 2 * radius * length;
    }

    @Override
    public Bounds bounds() {
        return new Bounds(x - radius, y - radius, x + alongX + radius, y + alongY + radius);
    }

    @Override
    public boolean contains(double px, double py) {
        double dx = px - x;
        double dy = py - y;
        double t = (dx * alongX + dy * alongY) / (alongX * alongX + alongY * alongY);
        double nearest = Math.clamp(t, 0.0, 1.0);
        double awayX = dx - nearest * alongX;
        double awayY = dy - nearest * alongY;
        return awayX * awayX + awayY * awayY <= radius * radius;
    }
}

static final class RoundedRectangle extends PlacedShape {
    private final double width;
    private final double height;
    private final double corner;

    RoundedRectangle(double x, double y, double width, double height, double corner) {
        super(x, y);
        this.width = width;
        this.height = height;
        this.corner = corner;
    }

    @Override
    public Kind kind() {
        return Kind.ROUNDED_RECTANGLE;
    }

    @Override
    public double area() {
        return width * height - (4 - Math.PI) * corner * corner;
    }

    @Override
    public Bounds bounds() {
        return new Bounds(x, y, x + width, y + height);
    }

    /** Within {@code corner} of the rectangle that the centres of the four corner circles span. */
    @Override
    public boolean contains(double px, double py) {
        double dx = Math.max(Math.max(x + corner - px, 0), px - (x + width - corner));
        double dy = Math.max(Math.max(y + corner - py, 0), py - (y + height - corner));
        return dx * dx + dy * dy <= corner * corner;
    }
}

static final class Point {
    double x;
    double y;

    Point(double x, double y) {
        this.x = x;
        this.y = y;
    }

    void moveBy(double dx, double dy) {
        x += dx;
        y += dy;
    }

    /** Twice the signed area of the triangle a, b, (x, y). */
    static double cross(Point a, Point b, double x, double y) {
        return (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
    }
}

static final class Triangle implements Shape {
    private final Point a;
    private final Point b;
    private final Point c;

    Triangle(Point a, Point b, Point c) {
        this.a = a;
        this.b = b;
        this.c = c;
    }

    @Override
    public Kind kind() {
        return Kind.TRIANGLE;
    }

    @Override
    public double area() {
        return Math.abs(Point.cross(a, b, c.x, c.y)) / 2;
    }

    @Override
    public Bounds bounds() {
        return new Bounds(
                Math.min(Math.min(a.x, b.x), c.x), Math.min(Math.min(a.y, b.y), c.y),
                Math.max(Math.max(a.x, b.x), c.x), Math.max(Math.max(a.y, b.y), c.y));
    }

    @Override
    public boolean contains(double px, double py) {
        double ab = Point.cross(a, b, px, py);
        double bc = Point.cross(b, c, px, py);
        double ca = Point.cross(c, a, px, py);
        return ab >= 0 && bc >= 0 && ca >= 0 || ab <= 0 && bc <= 0 && ca <= 0;
    }

    @Override
    public void moveBy(double dx, double dy) {
        a.moveBy(dx, dy);
        b.moveBy(dx, dy);
        c.moveBy(dx, dy);
    }
}

static final class Polygon implements Shape {
    private final Point[] corners;

    Polygon(Point[] corners) {
        this.corners = corners;
    }

    @Override
    public Kind kind() {
        return Kind.POLYGON;
    }

    @Override
    public double area() {
        double sum = 0;
        var last = corners[corners.length - 1];
        for (var corner : corners) {
            sum += last.x * corner.y - corner.x * last.y;
            last = corner;
        }
        return Math.abs(sum) / 2;
    }

    @Override
    public Bounds bounds() {
        double minX = Double.POSITIVE_INFINITY;
        double minY = Double.POSITIVE_INFINITY;
        double maxX = Double.NEGATIVE_INFINITY;
        double maxY = Double.NEGATIVE_INFINITY;
        for (var corner : corners) {
            minX = Math.min(minX, corner.x);
            minY = Math.min(minY, corner.y);
            maxX = Math.max(maxX, corner.x);
            maxY = Math.max(maxY, corner.y);
        }
        return new Bounds(minX, minY, maxX, maxY);
    }

    @Override
    public boolean contains(double px, double py) {
        boolean inside = false;
        var last = corners[corners.length - 1];
        for (var corner : corners) {
            if (corner.y > py != last.y > py && px < (last.x - corner.x) * (py - corner.y) / (last.y - corner.y) + corner.x) inside = !inside;
            last = corner;
        }
        return inside;
    }

    @Override
    public void moveBy(double dx, double dy) {
        for (var corner : corners) corner.moveBy(dx, dy);
    }
}

static double drawSize(Rng rng) {
    return 4 + rng.nextFloat() * 36;
}

// Arguments are evaluated from left to right, which is the order of the draws.
static Shape drawShape(Rng rng) {
    var kind = Kind.values()[rng.below(8)];
    double x = rng.nextFloat() * WORLD;
    double y = rng.nextFloat() * WORLD;
    return switch (kind) {
        case RECTANGLE -> new Rectangle(x, y, drawSize(rng), drawSize(rng));
        case CIRCLE -> new Circle(x, y, drawSize(rng));
        case ELLIPSE -> new Ellipse(x, y, drawSize(rng), drawSize(rng));
        case TRIANGLE -> new Triangle(new Point(x, y), new Point(x + drawSize(rng), y + drawSize(rng)), new Point(x - drawSize(rng), y + drawSize(rng)));
        case RING -> {
            double outer = drawSize(rng);
            yield new Ring(x, y, outer, outer * rng.nextFloat());
        }
        case CAPSULE -> new Capsule(x, y, drawSize(rng), drawSize(rng), drawSize(rng) / 2);
        case ROUNDED_RECTANGLE -> {
            double width = drawSize(rng);
            double height = drawSize(rng);
            yield new RoundedRectangle(x, y, width, height, rng.nextFloat() * Math.min(width, height) / 2);
        }
        case POLYGON -> {
            var corners = new Point[5 + rng.below(4)];
            for (int k = 0; k < corners.length; k++) {
                double angle = (double) k / corners.length * 2 * Math.PI;
                double distance = drawSize(rng);
                corners[k] = new Point(x + distance * Maths.cos(angle), y + distance * Maths.sin(angle));
            }
            yield new Polygon(corners);
        }
    };
}

record Drift(double dx, double dy) {
    static Drift draw(Rng rng) {
        return new Drift((rng.nextFloat() - 0.5) * 8, (rng.nextFloat() - 0.5) * 8);
    }
}

static final class Total {
    int count;
    double area;
    int hits;
}

void main(String[] args) {
    var setup = new Rng(11);
    var shapes = new Shape[SHAPES];
    for (int n = 0; n < SHAPES; n++) shapes[n] = drawShape(setup);

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var drifts = new Drift[DRIFTS];
        for (int n = 0; n < DRIFTS; n++) drifts[n] = Drift.draw(rng);
        double left = rng.nextFloat() * WINDOW;
        double top = rng.nextFloat() * WINDOW;
        var window = new Bounds(left, top, left + WINDOW, top + WINDOW);
        Map<Kind, Total> totals = new EnumMap<>(Kind.class);
        for (var kind : Kind.values()) totals.put(kind, new Total());

        for (int j = 0; j < SHAPES; j++) {
            var shape = shapes[j];
            var drift = drifts[j % DRIFTS];
            shape.moveBy(drift.dx, drift.dy);
            if (!shape.bounds().overlaps(window)) continue;
            var total = totals.get(shape.kind());
            total.count++;
            total.area += shape.area();
        }

        for (int n = 0; n < SAMPLES; n++) {
            var shape = shapes[rng.below(SHAPES)];
            var box = shape.bounds();
            double x = box.minX + rng.nextFloat() * (box.maxX - box.minX);
            double y = box.minY + rng.nextFloat() * (box.maxY - box.minY);
            if (shape.contains(x, y)) totals.get(shape.kind()).hits++;
        }

        var hash = new Hash();
        for (var total : totals.values()) {
            hash.add(total.count);
            hash.addFloat(total.area);
            hash.add(total.hits);
        }
        return hash.value();
    });
}
