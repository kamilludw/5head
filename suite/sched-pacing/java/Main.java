import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.stream.IntStream;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;

static final int CAMPAIGNS = 120;

void main(String[] args) {
    var pool = Pool.make(650, 4);
    var forecasts = pool.stream().map(Forecast::of).toList();
    int[] networkForecast = IntStream.range(0, 168).map(hour -> forecasts.stream().mapToInt(forecast -> forecast.hours()[hour]).sum()).toArray();

    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        List<Campaign> campaigns = new ArrayList<>(CAMPAIGNS);
        for (int c = 0; c < CAMPAIGNS; c++) campaigns.add(Campaign.draw(rng, pool, forecasts));
        var network = new Network(pool, forecasts, campaigns);
        for (int day = 0; day < Campaign.FLIGHT_DAYS; day++) {
            network.replan(day);
            int[] today = Arrays.copyOfRange(networkForecast, day % 7 * 24, day % 7 * 24 + 24);
            int wholeDay = Arrays.stream(today).sum();
            int soFar = 0;
            for (int h = 0; h < 24; h++) {
                int hour = day * 24 + h;
                network.disturb(rng, hour);
                network.serve(hour);
                soFar += today[h];
                network.steer(day, (double) soFar / wholeDay);
            }
            for (var c : campaigns) {
                if (!c.isInFlight(day)) continue;
                c.served += c.servedToday;
                hash.add(c.served);
                hash.addFloat(c.rate);
            }
        }
        for (var c : campaigns) {
            hash.add(c.goal);
            hash.add(c.shortfall());
        }
        return hash.value();
    });
}
