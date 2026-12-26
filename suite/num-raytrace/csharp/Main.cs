using FiveHead;

const int Width = 256;
const int Height = 192;
const int Reflections = 3;

Bench.Run(args, i =>
{
    var scene = Scene.Draw(new Rng((uint)i));
    var hash = new Hash();
    var total = new Vector(0, 0, 0);
    for (var row = 0; row < Height; row++)
    {
        for (var column = 0; column < Width; column++)
        {
            var colour = scene.Trace(RayThrough(scene.Camera, column, row), Reflections);
            total += colour;
            hash.Add(ToByte(colour.X) << 16 | ToByte(colour.Y) << 8 | ToByte(colour.Z));
        }
    }
    hash.AddFloat(total.X);
    hash.AddFloat(total.Y);
    hash.AddFloat(total.Z);
    return hash.Value;
});

static Ray RayThrough(Vector camera, int column, int row)
{
    var x = (2 * (column + 0.5) / Width - 1) * 0.8;
    var y = (1 - 2 * (row + 0.5) / Height) * 0.6 - 0.15;
    return new Ray(camera, new Vector(x, y, 1).Unit());
}

static uint ToByte(double channel) => (uint)Math.Floor(Math.Sqrt(Math.Min(channel, 1)) * 255 + 0.5);

internal readonly record struct Vector(double X, double Y, double Z)
{
    public static Vector operator +(Vector v, Vector w) => new(v.X + w.X, v.Y + w.Y, v.Z + w.Z);
    public static Vector operator -(Vector v, Vector w) => new(v.X - w.X, v.Y - w.Y, v.Z - w.Z);
    public static Vector operator *(Vector v, double k) => new(v.X * k, v.Y * k, v.Z * k);

    public double Dot(Vector v) => X * v.X + Y * v.Y + Z * v.Z;
    public double Length() => Math.Sqrt(Dot(this));
    public Vector Unit() => this * (1 / Length());
}

internal sealed record Material(Vector Colour, double Reflects);

internal sealed record Sphere(Vector Centre, double Radius, Material Material)
{
    public static Sphere Draw(Rng rng)
    {
        // Arguments are evaluated from left to right, which is the order of the draws.
        var radius = 0.3 + rng.Float() * 0.9;
        return new Sphere(
            new Vector(rng.Float() * 16 - 8, radius + rng.Float() * 2, rng.Float() * 16 - 4), radius,
            new Material(
                new Vector(0.2 + rng.Float() * 0.8, 0.2 + rng.Float() * 0.8, 0.2 + rng.Float() * 0.8),
                rng.Below(3) == 0 ? 0.7 : 0.1));
    }
}

internal sealed record Light(Vector Position, double Brightness)
{
    public static Light Draw(Rng rng) =>
        new(new Vector(rng.Float() * 20 - 10, 6 + rng.Float() * 6, rng.Float() * 10 - 10), 0.4 + rng.Float() * 0.3);
}

internal readonly record struct Hit(Vector Point, Vector Normal, Material Material);

internal readonly record struct Ray(Vector Origin, Vector Direction)
{
    private const double Near = 1e-6;

    public Vector At(double distance) => Origin + Direction * distance;

    /// <summary>Infinity if the ray misses.</summary>
    public double DistanceTo(Sphere sphere)
    {
        var fromCentre = Origin - sphere.Centre;
        var b = fromCentre.Dot(Direction);
        var c = fromCentre.Dot(fromCentre) - sphere.Radius * sphere.Radius;
        var discriminant = b * b - c;
        if (discriminant < 0) return double.PositiveInfinity;
        var root = Math.Sqrt(discriminant);
        if (-b - root > Near) return -b - root;
        if (-b + root > Near) return -b + root;
        return double.PositiveInfinity;
    }

    public double DistanceToFloor()
    {
        if (Direction.Y >= 0) return double.PositiveInfinity;
        var distance = -Origin.Y / Direction.Y;
        return distance > Near ? distance : double.PositiveInfinity;
    }
}

internal sealed record Scene(Vector Camera, Sphere[] Spheres, Light[] Lights)
{
    private const double Far = 1000;
    private const double Ambient = 0.1;

    private static readonly Vector Up = new(0, 1, 0);
    private static readonly Vector White = new(1, 1, 1);
    private static readonly Vector Horizon = new(0.8, 0.85, 0.9);
    private static readonly Vector Zenith = new(0.25, 0.45, 0.8);
    private static readonly Material LightSquare = new(new Vector(0.9, 0.9, 0.85), 0.2);
    private static readonly Material DarkSquare = new(new Vector(0.15, 0.2, 0.25), 0.2);

    public static Scene Draw(Rng rng)
    {
        var camera = new Vector(rng.Float() * 4 - 2, 2.5, -9);
        var spheres = new Sphere[40];
        for (var n = 0; n < spheres.Length; n++) spheres[n] = Sphere.Draw(rng);
        return new Scene(camera, spheres, [Light.Draw(rng), Light.Draw(rng)]);
    }

    public Vector Trace(Ray ray, int reflections)
    {
        if (FindHit(ray) is not { } hit) return SkyColour(ray.Direction);
        var reflected = ray.Direction - hit.Normal * (2 * ray.Direction.Dot(hit.Normal));
        var own = Shade(hit, reflected);
        if (reflections == 0) return own;
        var seen = Trace(new Ray(hit.Point, reflected), reflections - 1);
        return own * (1 - hit.Material.Reflects) + seen * hit.Material.Reflects;
    }

    private Hit? FindHit(Ray ray)
    {
        var nearest = Far;
        Sphere? found = null;
        foreach (var sphere in Spheres)
        {
            var distance = ray.DistanceTo(sphere);
            if (distance >= nearest) continue;
            nearest = distance;
            found = sphere;
        }
        var toFloor = ray.DistanceToFloor();
        if (toFloor < nearest)
        {
            var spot = ray.At(toFloor);
            var isLight = ((long)(Math.Floor(spot.X) + Math.Floor(spot.Z)) & 1) == 0;
            return new Hit(spot, Up, isLight ? LightSquare : DarkSquare);
        }
        if (found is null) return null;
        var point = ray.At(nearest);
        return new Hit(point, (point - found.Centre).Unit(), found.Material);
    }

    /// <summary>The light that falls on the point and comes back to the eye without reflections.</summary>
    private Vector Shade(Hit hit, Vector reflected)
    {
        var diffuse = Ambient;
        var highlight = 0.0;
        foreach (var light in Lights)
        {
            var toLight = light.Position - hit.Point;
            var distance = toLight.Length();
            var direction = toLight * (1 / distance);
            var facing = hit.Normal.Dot(direction);
            if (facing <= 0 || IsShadowed(new Ray(hit.Point, direction), distance)) continue;
            diffuse += light.Brightness * facing;
            var shine = Math.Max(reflected.Dot(direction), 0);
            for (var power = 1; power < 32; power *= 2) shine *= shine;
            highlight += light.Brightness * shine;
        }
        return hit.Material.Colour * diffuse + White * highlight;
    }

    private bool IsShadowed(Ray ray, double distance)
    {
        foreach (var sphere in Spheres)
        {
            if (ray.DistanceTo(sphere) < distance) return true;
        }
        return false;
    }

    private static Vector SkyColour(Vector direction)
    {
        var height = Math.Max(direction.Y, 0);
        return Horizon * (1 - height) + Zenith * height;
    }
}
