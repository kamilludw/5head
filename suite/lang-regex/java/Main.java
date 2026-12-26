import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int LOG_LINES = 40_000;
static final int LINES = 13_000;

static final Pattern DATE = Pattern.compile("([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z");
static final Pattern URL = Pattern.compile("(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\\?([a-z0-9=&_-]+)");
static final Pattern EMAIL = Pattern.compile("([a-z0-9._+-]+)@([a-z0-9-]+(?:\\.[a-z0-9-]+)+)");
static final Pattern PRICE = Pattern.compile("(EUR|GBP|SEK) ([0-9]+)\\.([0-9]{2})");
static final Pattern IP = Pattern.compile("\\b([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})\\b");
static final Pattern TAG = Pattern.compile("#([a-z][a-z0-9_]*)");

static final class HostUse {
    int matches;
    int parameters;
    int pathBytes;
}

static final class Spend {
    int matches;
    int cents;
}

static int toInt(Matcher matcher, int group) {
    return Integer.parseInt(matcher.group(group));
}

static void hashCounts(Hash hash, Map<String, Integer> counts) {
    new TreeMap<>(counts).forEach((key, count) -> {
        hash.addString(key);
        hash.add(count);
    });
}

static void scanDates(Hash hash, String text) {
    var months = new int[12];
    int seconds = 0;
    var date = DATE.matcher(text);
    while (date.find()) {
        months[toInt(date, 2) - 1]++;
        seconds += toInt(date, 4) * 3600 + toInt(date, 5) * 60 + toInt(date, 6);
    }
    for (int count : months) hash.add(count);
    hash.add(seconds);
}

static void scanUrls(Hash hash, String text) {
    var hosts = new HashMap<String, HostUse>();
    int secure = 0;
    var url = URL.matcher(text);
    while (url.find()) {
        if (url.group(1).equals("https")) secure++;
        var use = hosts.computeIfAbsent(url.group(2), _ -> new HostUse());
        use.matches++;
        use.parameters += url.group(4).split("&", -1).length;
        use.pathBytes += url.group(3).length();
    }
    new TreeMap<>(hosts).forEach((host, use) -> {
        hash.addString(host);
        hash.add(use.matches);
        hash.add(use.parameters);
        hash.add(use.pathBytes);
    });
    hash.add(secure);
}

static void scanEmails(Hash hash, String text) {
    var domains = new HashMap<String, Integer>();
    int nameBytes = 0;
    var email = EMAIL.matcher(text);
    while (email.find()) {
        domains.merge(email.group(2), 1, Integer::sum);
        nameBytes += email.group(1).length();
    }
    hashCounts(hash, domains);
    hash.add(nameBytes);
}

static void scanPrices(Hash hash, String text) {
    var currencies = new HashMap<String, Spend>();
    var price = PRICE.matcher(text);
    while (price.find()) {
        var spend = currencies.computeIfAbsent(price.group(1), _ -> new Spend());
        spend.matches++;
        spend.cents += toInt(price, 2) * 100 + toInt(price, 3);
    }
    new TreeMap<>(currencies).forEach((currency, spend) -> {
        hash.addString(currency);
        hash.add(spend.matches);
        hash.add(spend.cents);
    });
}

static void scanIps(Hash hash, String text) {
    int bad = 0;
    var ip = IP.matcher(text);
    while (ip.find()) {
        int address = 0;
        boolean isGood = true;
        for (int group = 1; group <= 4; group++) {
            int n = toInt(ip, group);
            isGood &= n < 256;
            address = (address << 8) + n;
        }
        if (isGood) hash.add(address);
        else bad++;
    }
    hash.add(bad);
}

static void scanTags(Hash hash, String text) {
    var tags = new HashMap<String, Integer>();
    var tag = TAG.matcher(text);
    while (tag.find()) tags.merge(tag.group(1), 1, Integer::sum);
    hashCounts(hash, tags);
}

void main(String[] args) {
    var setupRng = new Rng(1);
    var builder = new StringBuilder();
    var starts = new int[LOG_LINES + 1];
    for (int n = 0; n < LOG_LINES; n++) {
        builder.append(Log.makeLine(setupRng));
        starts[n + 1] = builder.length();
    }
    String log = builder.toString();

    Bench.run(args, i -> {
        int first = new Rng(i).below(LOG_LINES - LINES + 1);
        String text = log.substring(starts[first], starts[first + LINES]);
        var hash = new Hash();
        scanDates(hash, text);
        scanUrls(hash, text);
        scanEmails(hash, text);
        scanPrices(hash, text);
        scanIps(hash, text);
        scanTags(hash, text);
        var masked = EMAIL.matcher(text).replaceAll("***@$2").getBytes(StandardCharsets.UTF_8);
        if (i % 8 == 7) hash.addBytes(masked);
        else hash.add(masked.length);
        return hash.value();
    });
}
