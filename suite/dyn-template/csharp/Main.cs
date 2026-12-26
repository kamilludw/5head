using System.Text;
using FiveHead;

var pool = Pool.Make(5000, 1);

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    var templates = Array.ConvertAll(Templates.Sources, Template.Parse);
    var feeds = Pool.Countries.ToDictionary(country => country, _ => Feed.Make(rng));
    for (var n = 0; n < 4000; n++)
    {
        var screen = pool[rng.Below(pool.Length)];
        var html = Encoding.UTF8.GetBytes(templates[n % templates.Length].Render(feeds[screen.Country], Feed.ScreenScope(screen)));
        if (i % 8 == 7) hash.AddBytes(html);
        else hash.AddInt(html.Length);
    }
    return hash.Value;
});

internal static class Feed
{
    private const long Now = 1_798_000_000;

    private static readonly string[] Brands = ["Café \"Noir\"", "Ben & Søn's", "Fish <&> Chips", "Smørrebrød Hús", "Brød & Co", "L'Été"];
    private static readonly string[] Weathers = ["sunny", "cloudy", "rain", "snow", "fog"];
    private static readonly string[] Alerts = ["", "", "Wind > 90 km/h", "Black ice: don't drive", "Heat & smog"];
    private static readonly string[] Trains = ["IC", "RE", "S"];
    private static readonly string[] Places = ["Århus", "Köln", "Málaga", "Bath & Wells", "King's Lynn", "Tromsø", "Oslo S", "Paris-Est", "Gent"];
    private static readonly string[] Courses = ["Déjeuner", "Drinks", "Sweet & small"];
    private static readonly string[] Dishes = ["Flat white", "Mac & cheese", "Crème brûlée", "Shepherd's pie", "Soup \"du jour\"", "Rösti", "Bao <spicy>"];
    private static readonly string[] Labels = ["vegan", "gluten-free", "new!", "< 500 kcal"];
    private static readonly string[] Products = ["Umbrella", "Earbuds \"Pro\"", "Rain coat", "Men's boots", "Sun cream 50+", "Thermos & cup"];
    private static readonly string[] Teams = ["Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"];

    public static Value Make(Rng rng) => new ObjectValue(new()
    {
        ["brand"] = Pick(rng, Brands),
        ["now"] = Now + rng.Below(86_400),
        ["weather"] = new ObjectValue(new()
        {
            ["kind"] = Pick(rng, Weathers),
            ["high"] = rng.Below(35) - 5,
            ["alert"] = Pick(rng, Alerts),
            ["days"] = MakeList(rng, 5, 5, MakeDay),
        }),
        ["departures"] = MakeList(rng, 6, 6, MakeDeparture),
        ["menu"] = MakeList(rng, 2, 1, MakeCourse),
        ["offers"] = MakeList(rng, 4, 5, MakeOffer),
        ["fixtures"] = MakeList(rng, 6, 6, MakeFixture),
    });

    public static Value ScreenScope(Screen screen) => new ObjectValue(new()
    {
        ["screen"] = new ObjectValue(new()
        {
            ["code"] = screen.Code,
            ["name"] = screen.Name,
            ["city"] = screen.City,
            ["venue"] = screen.Venue,
            ["width"] = screen.Width,
            ["height"] = screen.Height,
            ["portrait"] = screen.Height > screen.Width,
            ["tags"] = new ListValue(Array.ConvertAll(screen.Tags, tag => (Value)tag)),
        }),
    });

    private static Value MakeDay(Rng rng) => new ObjectValue(new()
    {
        ["at"] = Now + rng.Below(10) * 86_400,
        ["kind"] = Pick(rng, Weathers),
        ["high"] = rng.Below(35) - 5,
        ["low"] = rng.Below(20) - 15,
        ["rain"] = rng.Below(3) * rng.Below(20),
    });

    private static Value MakeDeparture(Rng rng) => new ObjectValue(new()
    {
        ["at"] = Now + rng.Below(7200),
        ["line"] = $"{Pick(rng, Trains)} {1 + rng.Below(99)}",
        ["to"] = Pick(rng, Places),
        ["via"] = MakeList(rng, 0, 3, r => Pick(r, Places)),
        ["platform"] = 1 + rng.Below(24),
        ["delay"] = rng.Below(3) == 0 ? rng.Below(40) : 0,
    });

    private static Value MakeCourse(Rng rng) => new ObjectValue(new()
    {
        ["title"] = Pick(rng, Courses),
        ["dishes"] = MakeList(rng, 4, 4, MakeDish),
    });

    private static Value MakeDish(Rng rng) => new ObjectValue(new()
    {
        ["name"] = Pick(rng, Dishes),
        ["price"] = 250 + rng.Below(2500),
        ["hot"] = rng.Below(4) == 0,
        ["labels"] = MakeList(rng, 0, 2, r => Pick(r, Labels)),
    });

    private static Value MakeOffer(Rng rng) => new ObjectValue(new()
    {
        ["sku"] = rng.Below(1_000_000),
        ["name"] = Pick(rng, Products),
        ["price"] = 99 + rng.Below(150_000),
        ["was"] = rng.Below(2) * (150_000 + rng.Below(100_000)),
        ["left"] = rng.Below(3) == 0 ? 1 + rng.Below(9) : 0,
        ["ends"] = Now + rng.Below(1_000_000),
    });

    private static Value MakeFixture(Rng rng) => new ObjectValue(new()
    {
        ["home"] = Pick(rng, Teams),
        ["away"] = Pick(rng, Teams),
        ["at"] = Now + rng.Below(86_400),
        ["live"] = rng.Below(3) == 0,
        ["goals"] = rng.Below(5),
        ["against"] = rng.Below(5),
        ["minute"] = 1 + rng.Below(90),
        ["stake"] = rng.Below(2_000_000),
    });

    private static string Pick(Rng rng, string[] from) => from[rng.Below(from.Length)];

    /// <summary><paramref name="least"/> to <paramref name="least"/> + <paramref name="extra"/> items.</summary>
    private static ListValue MakeList(Rng rng, int least, int extra, Func<Rng, Value> item)
    {
        var items = new Value[least + rng.Below(extra + 1)];
        for (var k = 0; k < items.Length; k++) items[k] = item(rng);
        return new ListValue(items);
    }
}
