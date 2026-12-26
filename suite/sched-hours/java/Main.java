import java.util.ArrayList;
import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int SCREENS = 12_000;
static final int CAMPAIGNS = 60;

void main(String[] args) {
    var setup = new Rng(1);
    var screens = new ArrayList<Screen>(SCREENS);
    for (int s = 0; s < SCREENS; s++) screens.add(Screen.draw(setup));

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var window = Window.draw(rng);
        var campaigns = new ArrayList<Campaign>(CAMPAIGNS);
        for (int c = 0; c < CAMPAIGNS; c++) campaigns.add(Campaign.draw(rng, window));
        var dayparts = campaigns.stream().map(campaign -> campaign.planDayparts(window)).toList();

        var hash = new Hash();
        var totals = new int[CAMPAIGNS];
        for (int s = 0; s < SCREENS; s++) {
            var screen = screens.get(s);
            var available = screen.availability(window.drawExceptions(rng), window);
            for (var interval : available) {
                hash.add(interval.from());
                hash.add(interval.to());
            }
            for (int c = 0; c < CAMPAIGNS; c++) {
                if (!campaigns.get(c).runsOn(s)) continue;
                var slots = Intervals.intersect(available, dayparts.get(c).get(screen.zone()));
                int minutes = totalMinutes(slots);
                hash.add(slots.size());
                hash.add(minutes);
                totals[c] += minutes;
            }
        }
        for (int total : totals) hash.add(total);
        return hash.value();
    });
}

static int totalMinutes(List<Interval> intervals) {
    int minutes = 0;
    for (var interval : intervals) minutes += interval.to() - interval.from();
    return minutes;
}
