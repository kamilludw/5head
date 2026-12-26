internal sealed class Request
{
    public string Id { get; set; } = "";
    public ulong ReceivedUs { get; set; }
    public bool Test { get; set; }
    public Screen Screen { get; set; } = new();
    public List<Spot> Spots { get; init; } = [];
    public List<ulong> BlockedCategories { get; init; } = [];
    public List<string> BlockedDomains { get; init; } = [];

    public void Write(Writer w)
    {
        w.Text(1, Id);
        w.Int(2, ReceivedUs);
        w.Bool(3, Test);
        var screen = w.Open(4);
        Screen.Write(w);
        w.Close(screen);
        foreach (var spot in Spots)
        {
            var start = w.Open(5);
            spot.Write(w);
            w.Close(start);
        }
        w.Packed(6, BlockedCategories);
        foreach (var domain in BlockedDomains) w.TextElement(7, domain);
    }

    public static Request Read(Reader r)
    {
        var request = new Request();
        while (r.TryReadTag(out var tag))
        {
            switch (tag)
            {
                case (1, Wire.Bytes): request.Id = r.Text(); break;
                case (2, Wire.Varint): request.ReceivedUs = r.Varint(); break;
                case (3, Wire.Varint): request.Test = r.Bool(); break;
                case (4, Wire.Bytes): request.Screen = Screen.Read(r.Nested()); break;
                case (5, Wire.Bytes): request.Spots.Add(Spot.Read(r.Nested())); break;
                case (6, Wire.Bytes): r.Packed(request.BlockedCategories); break;
                case (7, Wire.Bytes): request.BlockedDomains.Add(r.Text()); break;
                default: r.Skip(tag.Wire); break;
            }
        }
        return request;
    }
}

internal sealed class Screen
{
    public string Code { get; set; } = "";
    public string Place { get; set; } = "";
    public long LatMicro { get; set; }
    public long LonMicro { get; set; }
    public ulong Width { get; set; }
    public ulong Height { get; set; }
    public byte[] Token { get; set; } = [];

    public void Write(Writer w)
    {
        w.Text(1, Code);
        w.Text(2, Place);
        w.Signed(3, LatMicro);
        w.Signed(4, LonMicro);
        w.Int(5, Width);
        w.Int(6, Height);
        w.Blob(7, Token);
    }

    public static Screen Read(Reader r)
    {
        var screen = new Screen();
        while (r.TryReadTag(out var tag))
        {
            switch (tag)
            {
                case (1, Wire.Bytes): screen.Code = r.Text(); break;
                case (2, Wire.Bytes): screen.Place = r.Text(); break;
                case (3, Wire.Varint): screen.LatMicro = r.Signed(); break;
                case (4, Wire.Varint): screen.LonMicro = r.Signed(); break;
                case (5, Wire.Varint): screen.Width = r.Varint(); break;
                case (6, Wire.Varint): screen.Height = r.Varint(); break;
                case (7, Wire.Bytes): screen.Token = r.Blob().ToArray(); break;
                default: r.Skip(tag.Wire); break;
            }
        }
        return screen;
    }
}

internal sealed class Spot
{
    public ulong Id { get; set; }
    public double Floor { get; set; }
    public double Impressions { get; set; }
    public List<ulong> DurationsMs { get; init; } = [];
    public List<Deal> Deals { get; init; } = [];

    public void Write(Writer w)
    {
        w.Int(1, Id);
        w.Double(2, Floor);
        w.Double(3, Impressions);
        w.Packed(4, DurationsMs);
        foreach (var deal in Deals)
        {
            var start = w.Open(5);
            deal.Write(w);
            w.Close(start);
        }
    }

    public static Spot Read(Reader r)
    {
        var spot = new Spot();
        while (r.TryReadTag(out var tag))
        {
            switch (tag)
            {
                case (1, Wire.Varint): spot.Id = r.Varint(); break;
                case (2, Wire.Fixed64): spot.Floor = r.Double(); break;
                case (3, Wire.Fixed64): spot.Impressions = r.Double(); break;
                case (4, Wire.Bytes): r.Packed(spot.DurationsMs); break;
                case (5, Wire.Bytes): spot.Deals.Add(Deal.Read(r.Nested())); break;
                default: r.Skip(tag.Wire); break;
            }
        }
        return spot;
    }
}

internal sealed class Deal
{
    public string Id { get; set; } = "";
    public double Price { get; set; }
    public long BalanceMicros { get; set; }

    public void Write(Writer w)
    {
        w.Text(1, Id);
        w.Double(2, Price);
        w.Signed(3, BalanceMicros);
    }

    public static Deal Read(Reader r)
    {
        var deal = new Deal();
        while (r.TryReadTag(out var tag))
        {
            switch (tag)
            {
                case (1, Wire.Bytes): deal.Id = r.Text(); break;
                case (2, Wire.Fixed64): deal.Price = r.Double(); break;
                case (3, Wire.Varint): deal.BalanceMicros = r.Signed(); break;
                default: r.Skip(tag.Wire); break;
            }
        }
        return deal;
    }
}

/// <summary>What the reader does not know yet.</summary>
internal sealed record Trace(ulong Session, uint Shard, string Origin)
{
    public void Write(Writer w)
    {
        w.Int(16, Session);
        w.Fixed32(17, Shard);
        w.Text(18, Origin);
    }
}
