import java.util.Arrays;
import java.util.Comparator;
import java.util.EnumMap;
import java.util.Formatter;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;
import java.util.stream.IntStream;

final class Summary {
    private static final Comparator<ScreenStats> MOST_SHOWN_SCREEN =
            Comparator.comparingLong((ScreenStats screen) -> screen.shownMs).reversed().thenComparing(screen -> screen.name);
    private static final Comparator<CampaignStats> MOST_SHOWN_CAMPAIGN =
            Comparator.comparingLong((CampaignStats campaign) -> campaign.shownMs).reversed().thenComparing(campaign -> campaign.name);
    private static final Comparator<ScreenStats> LEAST_RELIABLE =
            ((Comparator<ScreenStats>) (a, b) -> Long.compare(b.failed * a.plays, a.failed * b.plays)).thenComparing(screen -> screen.name);

    private int lines;
    private int unreadable;
    private final Map<Play.Status, Integer> statuses = new EnumMap<>(Play.Status.class);
    private final int[] playsPerHour = new int[24];
    private final IntStream.Builder loadsMs = IntStream.builder();
    private final Map<String, ScreenStats> screens = new HashMap<>();
    private final Map<String, CampaignStats> campaigns = new HashMap<>();

    private static final class ScreenStats {
        final String name;
        long plays;
        long failed;
        long shownMs;

        ScreenStats(String name) {
            this.name = name;
        }
    }

    private static final class CampaignStats {
        final String name;
        long plays;
        long shownMs;
        final Set<String> screens = new HashSet<>();

        CampaignStats(String name) {
            this.name = name;
        }
    }

    void add(String line) {
        lines++;
        Play.parse(line).ifPresentOrElse(this::add, () -> unreadable++);
    }

    private void add(Play play) {
        statuses.merge(play.status(), 1, Integer::sum);
        playsPerHour[play.hour()]++;
        loadsMs.add(play.loadMs());

        var screen = screens.computeIfAbsent(play.screen(), ScreenStats::new);
        screen.plays++;
        screen.shownMs += play.shownMs();
        if (play.status() == Play.Status.FAILED) screen.failed++;

        var campaign = campaigns.computeIfAbsent(play.campaign(), CampaignStats::new);
        campaign.plays++;
        campaign.shownMs += play.shownMs();
        campaign.screens.add(play.screen());
    }

    String report() {
        var out = new Formatter(Locale.US);
        out.format("%,d lines, %,d plays, %,d unreadable\n", lines, lines - unreadable, unreadable);
        out.format("ok %,d, failed %,d, skipped %,d\n", count(Play.Status.OK), count(Play.Status.FAILED), count(Play.Status.SKIPPED));
        int[] sortedLoads = loadsMs.build().sorted().toArray();
        out.format("load time in ms: %s\n", IntStream.of(50, 90, 95, 99, 100)
                .mapToObj(p -> "p" + p + " " + percentile(sortedLoads, p)).collect(Collectors.joining(", ")));

        out.format("\nPlays per hour\n");
        int busiest = Math.max(Arrays.stream(playsPerHour).max().orElseThrow(), 1);
        for (int hour = 0; hour < playsPerHour.length; hour++) {
            int count = playsPerHour[hour];
            out.format("  %02d %,7d %s\n", hour, count, "#".repeat(count * 40 / busiest));
        }

        var byScreen = screens.values().stream().sorted(MOST_SHOWN_SCREEN).toList();
        long totalShownMs = byScreen.stream().mapToLong(screen -> screen.shownMs).sum();
        out.format("\nTop screens of %d\n", byScreen.size());
        byScreen.stream().limit(10).forEach(screen -> out.format("  %-12s %,7d plays %10s %6s\n",
                screen.name, screen.plays, formatDuration(screen.shownMs), formatPercent(screen.shownMs, totalShownMs)));

        var byCampaign = campaigns.values().stream().sorted(MOST_SHOWN_CAMPAIGN).toList();
        out.format("\nTop campaigns of %d\n", byCampaign.size());
        byCampaign.stream().limit(10).forEach(campaign -> out.format("  %-12s %,7d plays %10s %6s on %d screens\n",
                campaign.name, campaign.plays, formatDuration(campaign.shownMs), formatPercent(campaign.shownMs, totalShownMs), campaign.screens.size()));

        out.format("\nLeast reliable screens\n");
        var worst = byScreen.stream().filter(screen -> screen.plays >= 100).sorted(LEAST_RELIABLE);
        worst.limit(10).forEach(screen -> out.format("  %-12s %,7d of %,d failed, %s\n",
                screen.name, screen.failed, screen.plays, formatPercent(screen.failed, screen.plays)));
        return out.toString();
    }

    private int count(Play.Status status) {
        return statuses.getOrDefault(status, 0);
    }

    /** By nearest rank. */
    private static int percentile(int[] sorted, int p) {
        int rank = Math.ceilDiv(p * sorted.length, 100);
        return rank == 0 ? 0 : sorted[rank - 1];
    }

    private static String formatDuration(long ms) {
        long seconds = ms / 1000;
        return String.format(Locale.US, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60);
    }

    /** One decimal, rounded half up. */
    private static String formatPercent(long part, long whole) {
        long tenths = (part * 2000 + whole) / (whole * 2);
        return tenths / 10 + "." + tenths % 10 + "%";
    }
}
