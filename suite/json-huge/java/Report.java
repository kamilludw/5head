import com.fasterxml.jackson.annotation.JsonInclude;
import com.fasterxml.jackson.annotation.JsonProperty;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.function.BiFunction;

record Report(String owner, int generatedAt, int panels, long weekly, List<CountryGroup> countries, List<NetworkSummary> networks) {
    record Query(int minWeekly, String excludedVenue, int budget, int markupPct) {}

    static Report of(Catalogue catalogue, Query query) {
        var byCountry = new HashMap<String, Map<String, Map<String, List<Item>>>>();
        var networks = new ArrayList<NetworkSummary>();
        for (var network : catalogue.networks()) {
            int panels = 0;
            long weekly = 0;
            for (var site : network.sites()) {
                if (site.venue().equals(query.excludedVenue)) continue;
                for (var panel : site.panels()) {
                    if (panel.weekly() < query.minWeekly) continue;
                    panels++;
                    weekly += panel.weekly();
                    byCountry.computeIfAbsent(site.address().country(), _ -> new HashMap<>())
                            .computeIfAbsent(site.address().city(), _ -> new HashMap<>())
                            .computeIfAbsent(site.venue(), _ -> new ArrayList<>())
                            .add(Item.of(network, site, panel, query));
                }
            }
            networks.add(new NetworkSummary(
                    network.id(), network.name(), network.contact().email(), network.contact().phone(), network.sites().size(), panels, weekly));
        }
        networks.sort(Comparator.comparingLong(NetworkSummary::weekly).reversed().thenComparingInt(NetworkSummary::id));

        var countries = sortedGroups(byCountry, CountryGroup::of);
        return new Report(
                catalogue.owner(), catalogue.generatedAt(), countries.stream().mapToInt(CountryGroup::panels).sum(),
                countries.stream().mapToLong(CountryGroup::weekly).sum(), countries, networks);
    }

    private static <T, G> List<G> sortedGroups(Map<String, T> byName, BiFunction<String, T, G> toGroup) {
        return byName.entrySet().stream().sorted(Map.Entry.comparingByKey()).map(entry -> toGroup.apply(entry.getKey(), entry.getValue())).toList();
    }

    record CountryGroup(String country, int panels, long weekly, List<CityGroup> cities) {
        static CountryGroup of(String country, Map<String, Map<String, List<Item>>> byCity) {
            var cities = sortedGroups(byCity, CityGroup::of);
            return new CountryGroup(
                    country, cities.stream().mapToInt(CityGroup::panels).sum(), cities.stream().mapToLong(CityGroup::weekly).sum(), cities);
        }
    }

    record CityGroup(String city, int panels, long weekly, List<VenueGroup> venues) {
        static CityGroup of(String city, Map<String, List<Item>> byVenue) {
            var venues = sortedGroups(byVenue, VenueGroup::of);
            return new CityGroup(
                    city, venues.stream().mapToInt(VenueGroup::panels).sum(), venues.stream().mapToLong(VenueGroup::weekly).sum(), venues);
        }
    }

    @JsonInclude(JsonInclude.Include.NON_ABSENT)
    record VenueGroup(String venue, int panels, long weekly, OptionalInt lowestCpm, OptionalInt highestCpm, List<Item> items) {
        static VenueGroup of(String venue, List<Item> items) {
            items.sort(Comparator.comparingInt(Item::weekly).reversed().thenComparing(Item::id));
            long weekly = 0;
            int lowest = Integer.MAX_VALUE;
            int highest = Integer.MIN_VALUE;
            for (var item : items) {
                weekly += item.weekly;
                for (int cpm : item.cpm.values()) {
                    lowest = Math.min(lowest, cpm);
                    highest = Math.max(highest, cpm);
                }
            }
            boolean hasRates = lowest <= highest;
            return new VenueGroup(
                    venue, items.size(), weekly, hasRates ? OptionalInt.of(lowest) : OptionalInt.empty(),
                    hasRates ? OptionalInt.of(highest) : OptionalInt.empty(), items);
        }
    }

    enum Orientation {
        @JsonProperty("portrait") PORTRAIT,
        @JsonProperty("landscape") LANDSCAPE
    }

    @JsonInclude(JsonInclude.Include.NON_ABSENT)
    record Item(
            String id, Optional<String> title, int network, String site, String street, Optional<String> zip, int lat, int lon, int width, int height,
            Orientation orientation, boolean audio, Optional<String> since, int openHours, int weekly, int blockedMask, Map<Catalogue.Daypart, Integer> cpm,
            @JsonInclude(JsonInclude.Include.NON_EMPTY) List<String> tags, Optional<String> photo, Optional<String> notes) {
        static Item of(Catalogue.Network network, Catalogue.Site site, Catalogue.Panel panel, Query query) {
            int width = panel.size().width();
            int height = panel.size().height();
            int openHours = 0;
            for (var hours : panel.hours()) openHours += hours.closes() - hours.opens();
            int blockedMask = 0;
            for (int category : panel.blocked()) blockedMask |= 1 << category;
            var cpm = new EnumMap<Catalogue.Daypart, Integer>(Catalogue.Daypart.class);
            for (var rate : panel.rates()) {
                if (rate.minSpend().orElse(0) <= query.budget) cpm.put(rate.daypart(), rate.cpm() * (100 + query.markupPct) / 100);
            }
            return new Item(
                    panel.code(), panel.label(), network.id(), site.ref(), site.address().street(), site.address().zip(), site.position().lat(),
                    site.position().lon(), width, height, height > width ? Orientation.PORTRAIT : Orientation.LANDSCAPE, panel.audio(), panel.installed(),
                    openHours, panel.weekly(), blockedMask, cpm, panel.tags(), panel.photos().flatMap(Item::largest).map(Catalogue.Photo::url), site.notes());
        }

        /** The first of equals. */
        private static Optional<Catalogue.Photo> largest(List<Catalogue.Photo> photos) {
            return photos.stream().max(Comparator.comparingInt(photo -> photo.width() * photo.height()));
        }
    }

    @JsonInclude(JsonInclude.Include.NON_ABSENT)
    record NetworkSummary(int id, String name, String email, Optional<String> phone, int sites, int panels, long weekly) {}
}
