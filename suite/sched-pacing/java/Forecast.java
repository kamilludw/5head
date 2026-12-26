import java.util.stream.IntStream;
import lib.Screen;

/** What a screen is expected to deliver, by hour of the week and by day of the week. */
record Forecast(int[] hours, int[] days) {
    static Forecast of(Screen screen) {
        int[] hours = screen.hourlyImpressions();
        int[] days = IntStream.range(0, 7).map(day -> IntStream.range(day * 24, day * 24 + 24).map(hour -> hours[hour]).sum()).toArray();
        return new Forecast(hours, days);
    }
}
