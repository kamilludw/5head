using FiveHead;

const int ShapeCount = 300_000;
const double WindowSize = 2000;

var setup = new Rng(11);
var shapes = new IShape[ShapeCount];
for (var n = 0; n < shapes.Length; n++) shapes[n] = Shapes.Draw(setup);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var drifts = new (double X, double Y)[64];
    for (var n = 0; n < drifts.Length; n++) drifts[n] = ((rng.Float() - 0.5) * 8, (rng.Float() - 0.5) * 8);
    var (left, top) = (rng.Float() * WindowSize, rng.Float() * WindowSize);
    var window = new Box(left, top, left + WindowSize, top + WindowSize);
    var totals = new Total[Enum.GetValues<Kind>().Length];

    for (var j = 0; j < shapes.Length; j++)
    {
        var shape = shapes[j];
        var (dx, dy) = drifts[j % drifts.Length];
        shape.MoveBy(dx, dy);
        if (!shape.Bounds().Overlaps(window)) continue;
        ref var total = ref totals[(int)shape.Kind];
        total.Count++;
        total.Area += shape.Area();
    }

    for (var n = 0; n < 200_000; n++)
    {
        var shape = shapes[rng.Below(ShapeCount)];
        var box = shape.Bounds();
        var x = box.MinX + rng.Float() * (box.MaxX - box.MinX);
        var y = box.MinY + rng.Float() * (box.MaxY - box.MinY);
        if (shape.Contains(x, y)) totals[(int)shape.Kind].Hits++;
    }

    var hash = new Hash();
    foreach (var total in totals)
    {
        hash.AddInt(total.Count);
        hash.AddFloat(total.Area);
        hash.AddInt(total.Hits);
    }
    return hash.Value;
});

internal struct Total
{
    public int Count;
    public double Area;
    public int Hits;
}

internal enum Kind { Rectangle, Circle, Ellipse, Triangle, Ring, Capsule, RoundedRectangle, Polygon }

internal interface IShape
{
    Kind Kind { get; }
    double Area();
    Box Bounds();
    bool Contains(double x, double y);
    void MoveBy(double dx, double dy);
}

internal readonly record struct Point(double X, double Y)
{
    public Point MovedBy(double dx, double dy) => new(X + dx, Y + dy);
}

internal readonly record struct Box(double MinX, double MinY, double MaxX, double MaxY)
{
    public static Box Around(Point centre, double radiusX, double radiusY) =>
        new(centre.X - radiusX, centre.Y - radiusY, centre.X + radiusX, centre.Y + radiusY);

    public bool Overlaps(Box other) => MinX <= other.MaxX && MaxX >= other.MinX && MinY <= other.MaxY && MaxY >= other.MinY;
}

internal sealed class Rectangle(Point at, double width, double height) : IShape
{
    public Kind Kind => Kind.Rectangle;
    public double Area() => width * height;
    public Box Bounds() => new(at.X, at.Y, at.X + width, at.Y + height);
    public bool Contains(double x, double y) => x >= at.X && x <= at.X + width && y >= at.Y && y <= at.Y + height;
    public void MoveBy(double dx, double dy) => at = at.MovedBy(dx, dy);
}

internal sealed class Circle(Point centre, double radius) : IShape
{
    public Kind Kind => Kind.Circle;
    public double Area() => Math.PI * radius * radius;
    public Box Bounds() => Box.Around(centre, radius, radius);

    public bool Contains(double x, double y)
    {
        var (dx, dy) = (x - centre.X, y - centre.Y);
        return dx * dx + dy * dy <= radius * radius;
    }

    public void MoveBy(double dx, double dy) => centre = centre.MovedBy(dx, dy);
}

internal sealed class Ellipse(Point centre, double radiusX, double radiusY) : IShape
{
    public Kind Kind => Kind.Ellipse;
    public double Area() => Math.PI * radiusX * radiusY;
    public Box Bounds() => Box.Around(centre, radiusX, radiusY);

    public bool Contains(double x, double y)
    {
        var (dx, dy) = ((x - centre.X) / radiusX, (y - centre.Y) / radiusY);
        return dx * dx + dy * dy <= 1;
    }

    public void MoveBy(double dx, double dy) => centre = centre.MovedBy(dx, dy);
}

internal sealed class Triangle(Point a, Point b, Point c) : IShape
{
    public Kind Kind => Kind.Triangle;
    public double Area() => Math.Abs(Cross(a, b, c.X, c.Y)) / 2;

    public Box Bounds() => new(
        Math.Min(Math.Min(a.X, b.X), c.X), Math.Min(Math.Min(a.Y, b.Y), c.Y),
        Math.Max(Math.Max(a.X, b.X), c.X), Math.Max(Math.Max(a.Y, b.Y), c.Y));

    public bool Contains(double x, double y)
    {
        var ab = Cross(a, b, x, y);
        var bc = Cross(b, c, x, y);
        var ca = Cross(c, a, x, y);
        return ab >= 0 && bc >= 0 && ca >= 0 || ab <= 0 && bc <= 0 && ca <= 0;
    }

    public void MoveBy(double dx, double dy)
    {
        a = a.MovedBy(dx, dy);
        b = b.MovedBy(dx, dy);
        c = c.MovedBy(dx, dy);
    }

    /// <summary>Twice the signed area of the triangle a, b, (x, y).</summary>
    private static double Cross(Point a, Point b, double x, double y) => (b.X - a.X) * (y - a.Y) - (b.Y - a.Y) * (x - a.X);
}

internal sealed class Ring(Point centre, double outer, double inner) : IShape
{
    public Kind Kind => Kind.Ring;
    public double Area() => Math.PI * (outer * outer - inner * inner);
    public Box Bounds() => Box.Around(centre, outer, outer);

    public bool Contains(double x, double y)
    {
        var (dx, dy) = (x - centre.X, y - centre.Y);
        var square = dx * dx + dy * dy;
        return square <= outer * outer && square >= inner * inner;
    }

    public void MoveBy(double dx, double dy) => centre = centre.MovedBy(dx, dy);
}

/// <param name="along">From one end of the segment to the other; never negative.</param>
internal sealed class Capsule(Point from, Point along, double radius) : IShape
{
    public Kind Kind => Kind.Capsule;
    public double Area() => Math.PI * radius * radius + 2 * radius * Math.Sqrt(along.X * along.X + along.Y * along.Y);
    public Box Bounds() => new(from.X - radius, from.Y - radius, from.X + along.X + radius, from.Y + along.Y + radius);

    public bool Contains(double x, double y)
    {
        var (dx, dy) = (x - from.X, y - from.Y);
        var t = (dx * along.X + dy * along.Y) / (along.X * along.X + along.Y * along.Y);
        var nearest = Math.Clamp(t, 0, 1);
        var (awayX, awayY) = (dx - nearest * along.X, dy - nearest * along.Y);
        return awayX * awayX + awayY * awayY <= radius * radius;
    }

    public void MoveBy(double dx, double dy) => from = from.MovedBy(dx, dy);
}

internal sealed class RoundedRectangle(Point at, double width, double height, double corner) : IShape
{
    public Kind Kind => Kind.RoundedRectangle;
    public double Area() => width * height - (4 - Math.PI) * corner * corner;
    public Box Bounds() => new(at.X, at.Y, at.X + width, at.Y + height);

    /// <summary>Within <c>corner</c> of the rectangle that the centres of the four corner circles span.</summary>
    public bool Contains(double x, double y)
    {
        var dx = Math.Max(Math.Max(at.X + corner - x, 0), x - (at.X + width - corner));
        var dy = Math.Max(Math.Max(at.Y + corner - y, 0), y - (at.Y + height - corner));
        return dx * dx + dy * dy <= corner * corner;
    }

    public void MoveBy(double dx, double dy) => at = at.MovedBy(dx, dy);
}

internal sealed class Polygon(Point[] corners) : IShape
{
    public Kind Kind => Kind.Polygon;

    public double Area()
    {
        var sum = 0.0;
        var last = corners[^1];
        foreach (var corner in corners)
        {
            sum += last.X * corner.Y - corner.X * last.Y;
            last = corner;
        }
        return Math.Abs(sum) / 2;
    }

    public Box Bounds()
    {
        var (minX, minY) = (double.PositiveInfinity, double.PositiveInfinity);
        var (maxX, maxY) = (double.NegativeInfinity, double.NegativeInfinity);
        foreach (var (x, y) in corners)
        {
            minX = Math.Min(minX, x);
            minY = Math.Min(minY, y);
            maxX = Math.Max(maxX, x);
            maxY = Math.Max(maxY, y);
        }
        return new Box(minX, minY, maxX, maxY);
    }

    public bool Contains(double x, double y)
    {
        var inside = false;
        var last = corners[^1];
        foreach (var corner in corners)
        {
            if (corner.Y > y != last.Y > y && x < (last.X - corner.X) * (y - corner.Y) / (last.Y - corner.Y) + corner.X) inside = !inside;
            last = corner;
        }
        return inside;
    }

    public void MoveBy(double dx, double dy)
    {
        for (var k = 0; k < corners.Length; k++) corners[k] = corners[k].MovedBy(dx, dy);
    }
}

internal static class Shapes
{
    private const double World = 4000;

    // Arguments are evaluated from left to right, which is the order of the draws.
    public static IShape Draw(Rng rng)
    {
        var kind = (Kind)rng.Below(8);
        var at = new Point(rng.Float() * World, rng.Float() * World);
        return kind switch
        {
            Kind.Rectangle => new Rectangle(at, DrawSize(rng), DrawSize(rng)),
            Kind.Circle => new Circle(at, DrawSize(rng)),
            Kind.Ellipse => new Ellipse(at, DrawSize(rng), DrawSize(rng)),
            Kind.Triangle => new Triangle(at, at.MovedBy(DrawSize(rng), DrawSize(rng)), at.MovedBy(-DrawSize(rng), DrawSize(rng))),
            Kind.Ring => DrawRing(rng, at),
            Kind.Capsule => new Capsule(at, new Point(DrawSize(rng), DrawSize(rng)), DrawSize(rng) / 2),
            Kind.RoundedRectangle => DrawRoundedRectangle(rng, at),
            _ => DrawPolygon(rng, at),
        };
    }

    private static double DrawSize(Rng rng) => 4 + rng.Float() * 36;

    private static Ring DrawRing(Rng rng, Point centre)
    {
        var outer = DrawSize(rng);
        return new Ring(centre, outer, outer * rng.Float());
    }

    private static RoundedRectangle DrawRoundedRectangle(Rng rng, Point at)
    {
        var (width, height) = (DrawSize(rng), DrawSize(rng));
        return new RoundedRectangle(at, width, height, rng.Float() * Math.Min(width, height) / 2);
    }

    private static Polygon DrawPolygon(Rng rng, Point centre)
    {
        var corners = new Point[5 + rng.Below(4)];
        for (var k = 0; k < corners.Length; k++)
        {
            var angle = (double)k / corners.Length * 2 * Math.PI;
            var distance = DrawSize(rng);
            corners[k] = centre.MovedBy(distance * Maths.Cos(angle), distance * Maths.Sin(angle));
        }
        return new Polygon(corners);
    }
}
