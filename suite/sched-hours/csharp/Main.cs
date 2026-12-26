using FiveHead;

const int Screens = 12_000;
const int Campaigns = 60;

var setup = new Rng(1);
var screens = new Screen[Screens];
for (var s = 0; s < screens.Length; s++) screens[s] = Screen.Draw(setup);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var window = Window.Draw(rng);
    var campaigns = new Campaign[Campaigns];
    for (var c = 0; c < campaigns.Length; c++) campaigns[c] = Campaign.Draw(rng, window);
    // For each campaign and zone.
    var dayparts = Array.ConvertAll(campaigns, campaign => campaign.PlanDayparts(window));

    var hash = new Hash();
    var totals = new int[Campaigns];
    for (var s = 0; s < screens.Length; s++)
    {
        var available = screens[s].Availability(window.DrawExceptions(rng), window);
        foreach (var (from, to) in available)
        {
            hash.AddInt(from);
            hash.AddInt(to);
        }
        for (var c = 0; c < campaigns.Length; c++)
        {
            if (!campaigns[c].RunsOn(s)) continue;
            var slots = Intervals.Intersect(available, dayparts[c][screens[s].ZoneIndex]);
            var minutes = 0;
            foreach (var (from, to) in slots) minutes += to - from;
            hash.AddInt(slots.Count);
            hash.AddInt(minutes);
            totals[c] += minutes;
        }
    }
    foreach (var total in totals) hash.AddInt(total);
    return hash.Value;
});
