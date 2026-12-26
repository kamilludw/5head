package lib;

import java.util.List;

/**
 * One digital screen in the fake inventory pool.
 *
 * @param closeHour exclusive; at most 24
 * @param blockedCategories bit c is set if advertiser category c may not run here
 */
public record Screen(
        int id, String code, String name, String country, String city, double lat, double lon, String venue, int width, int height,
        int floorCents, int weeklyImpressions, int openHour, int closeHour, int blockedCategories, List<String> tags) {

    /** What to expect in each hour of the week, Monday 00:00 first; 0 while the screen is off. */
    public int[] hourlyImpressions() {
        var rng = new Rng(id);
        var hours = new int[168];
        for (int h = 0; h < hours.length; h++) {
            int hour = h % 24;
            if (hour < openHour || hour >= closeHour) continue;
            int commute = hour == 8 || hour == 17 ? 3 : 1;
            int weekend = h >= 120 ? 2 : 3;
            hours[h] = (int) ((long) weeklyImpressions * commute * weekend * (50 + rng.below(100)) / 50_000);
        }
        return hours;
    }

    public void addTo(Hash hash) {
        hash.add(id);
        for (var text : List.of(code, name, country, city, venue)) hash.addString(text);
        for (var tag : tags) hash.addString(tag);
        hash.addFloat(lat);
        hash.addFloat(lon);
        for (int n : new int[] {width, height, floorCents, weeklyImpressions, openHour, closeHour, blockedCategories}) hash.add(n);
    }
}
