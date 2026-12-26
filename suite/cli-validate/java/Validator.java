import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Formatter;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Optional;
import java.util.OptionalLong;
import java.util.Set;
import java.util.stream.Collectors;
import tools.jackson.databind.JsonNode;

final class Validator {
    private static final long MAX_BUDGET_CENTS = 1_000_000_000;

    private static final Set<String> CURRENCIES = Set.of("DKK", "EUR", "GBP", "NOK", "PLN", "SEK");
    private static final Set<String> COUNTRIES = Set.of("BE", "DK", "ES", "FI", "GB", "IE", "NL", "NO", "PL", "SE");
    private static final Set<String> VENUES = Set.of(
            "airport", "bus_shelter", "cinema", "gym", "mall", "metro", "office", "pub", "rail", "retail", "street", "supermarket");

    private static final List<String> CAMPAIGN_PROPERTIES = List.of(
            "id", "advertiser", "start", "end", "budgetCents", "dailyCapCents", "maxCpmCents", "countries", "venues", "hours", "creatives");

    private record Campaign(
            Optional<String> id, OptionalLong days, OptionalLong budgetCents, List<String> countries, List<String> creatives, boolean isValid) {
        static final Campaign UNREADABLE = new Campaign(Optional.empty(), OptionalLong.empty(), OptionalLong.empty(), List.of(), List.of(), false);
    }

    private final Reader reader = new Reader();
    private final Set<String> creativeIds = new HashSet<>();
    private final Set<String> campaignIds = new HashSet<>();

    private Validator() {}

    /** Returns the report. */
    static String validate(JsonNode config) {
        return new Validator().report(config);
    }

    private String report(JsonNode config) {
        var root = reader.object(config, "config", List.of("version", "currency", "creatives", "campaigns"));
        reader.integer(root, "version", "config", 1, 1);
        var currency = reader.text(root, "currency", "config").orElse("");
        if (!currency.isEmpty() && !CURRENCIES.contains(currency)) reader.error("config.currency", "\"" + currency + "\" is unknown");

        var creatives = new ArrayList<Optional<String>>();
        for (var value : reader.list(root, "creatives", "config")) creatives.add(readCreative(value, "creatives[" + creatives.size() + "]"));
        var campaigns = new ArrayList<Campaign>();
        for (var value : reader.list(root, "campaigns", "config")) campaigns.add(readCampaign(value, "campaigns[" + campaigns.size() + "]"));

        var used = campaigns.stream().flatMap(campaign -> campaign.creatives().stream()).collect(Collectors.toSet());
        for (int i = 0; i < creatives.size(); i++) {
            var path = "creatives[" + i + "]";
            creatives.get(i).filter(id -> !used.contains(id)).ifPresent(id -> reader.warn(path, "\"" + id + "\" is not used"));
        }

        var valid = campaigns.stream().filter(Campaign::isValid).toList();
        long total = valid.stream().mapToLong(campaign -> campaign.budgetCents().orElse(0)).sum();
        var out = new Formatter(Locale.US);
        out.format("%d creatives, %d campaigns\n\n", creatives.size(), campaigns.size());
        formatFindings(out, "Errors", reader.errors);
        formatFindings(out, "Warnings", reader.warnings);
        out.format("Campaigns\n  %-24s days %14s  %-10s  countries\n", "id", "budget", "status");
        for (var campaign : campaigns) formatCampaign(out, campaign);
        out.format("\n%d of %d campaigns are ok, with a budget of %s %s\n", valid.size(), campaigns.size(), formatCents(total), currency);
        return out.toString();
    }

    private Optional<String> readCreative(JsonNode value, String path) {
        var creative = reader.object(value, path, List.of("id", "width", "height", "seconds"));
        if (creative.isMissingNode()) return Optional.empty();
        var id = reader.id(creative, path, creativeIds);
        reader.integer(creative, "width", path, 1, 7680);
        reader.integer(creative, "height", path, 1, 7680);
        reader.integer(creative, "seconds", path, 5, 60);
        return id;
    }

    private Campaign readCampaign(JsonNode value, String path) {
        int errorsBefore = reader.errors.size();
        var campaign = reader.object(value, path, CAMPAIGN_PROPERTIES);
        if (campaign.isMissingNode()) return Campaign.UNREADABLE;
        var id = reader.id(campaign, path, campaignIds);
        reader.text(campaign, "advertiser", path);
        var days = readDays(campaign, path);

        var budget = reader.integer(campaign, "budgetCents", path, 1, MAX_BUDGET_CENTS);
        var dailyCap = reader.integer(campaign, "dailyCapCents", path, 1, budget.orElse(MAX_BUDGET_CENTS));
        if (budget.isPresent() && dailyCap.isPresent() && days.isPresent()) {
            long spendable = dailyCap.getAsLong() * days.getAsLong();
            if (spendable < budget.getAsLong()) {
                reader.warn(path + ".dailyCapCents", "allows only " + formatCents(spendable) + " of " + formatCents(budget.getAsLong()) + " to be spent");
            }
        }
        reader.integer(campaign, "maxCpmCents", path, 50, 10_000);

        var countries = reader.names(campaign, "countries", path, COUNTRIES::contains);
        reader.names(campaign, "venues", path, VENUES::contains);
        var hoursPath = path + ".hours";
        var hours = reader.object(campaign.path("hours"), hoursPath, List.of("from", "to"));
        if (!hours.isMissingNode()) {
            var from = reader.integer(hours, "from", hoursPath, 0, 23);
            reader.integer(hours, "to", hoursPath, from.orElse(0) + 1, 24);
        }
        var creatives = reader.names(campaign, "creatives", path, creativeIds::contains);
        return new Campaign(id, days, budget, countries, creatives, reader.errors.size() == errorsBefore);
    }

    /** First and last day included. */
    private OptionalLong readDays(JsonNode campaign, String path) {
        var start = reader.date(campaign, "start", path);
        var end = reader.date(campaign, "end", path);
        if (start.isEmpty() || end.isEmpty()) return OptionalLong.empty();
        if (end.get().isBefore(start.get())) {
            reader.error(path + ".end", "is before the start");
            return OptionalLong.empty();
        }
        return OptionalLong.of(ChronoUnit.DAYS.between(start.get(), end.get()) + 1);
    }

    private static void formatFindings(Formatter out, String title, List<Reader.Finding> findings) {
        var lines = findings.stream().map(finding -> "  %-32s %s\n".formatted(finding.path(), finding.message())).sorted();
        out.format("%s (%d)\n%s\n", title, findings.size(), lines.collect(Collectors.joining()));
    }

    private static void formatCampaign(Formatter out, Campaign campaign) {
        var days = campaign.days().isPresent() ? Long.toString(campaign.days().getAsLong()) : "-";
        var budget = campaign.budgetCents().isPresent() ? formatCents(campaign.budgetCents().getAsLong()) : "-";
        var status = campaign.isValid() ? "ok" : "has errors";
        out.format("  %-24s %4s %14s  %-10s  %s\n", campaign.id().orElse("-"), days, budget, status, String.join(" ", campaign.countries()));
    }

    private static String formatCents(long cents) {
        return String.format(Locale.US, "%,d.%02d", cents / 100, cents % 100);
    }
}
