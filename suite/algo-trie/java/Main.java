import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int NAMES = 100_000;
static final int NAMES_TODAY = 2000;
static final int SUGGESTIONS = 1000;
static final int LOOKUPS = 4000;

static String drawText(Rng rng, List<Name> today, List<Name> names) {
    var from = rng.below(8) == 0 ? today : names;
    return from.get(rng.below(from.size())).text();
}

static String misspell(Rng rng, String text) {
    int at = rng.below(text.length());
    int kind = rng.below(3);
    var misspelt = new StringBuilder(text);
    if (kind < 2) misspelt.deleteCharAt(at);
    if (kind > 0) misspelt.insert(at, (char) ('a' + rng.below(26)));
    return misspelt.toString();
}

static void hashNames(Hash hash, List<Name> names) {
    hash.add(names.size());
    for (var name : names) hash.add(name.id());
}

void main(String[] args) {
    var names = Name.drawMany(new Rng(1), 0, NAMES);
    var index = new Trie(names);

    Bench.run(args, i -> {
        var rng = new Rng(i + 2);
        var hash = new Hash();
        var today = Name.drawMany(rng, NAMES, NAMES_TODAY);
        var todayIndex = new Trie(today);

        for (int n = 0; n < SUGGESTIONS; n++) {
            String text = drawText(rng, today, names);
            String prefix = text.substring(0, Math.min(1 + rng.below(6), text.length()));
            var found = index.suggest(prefix);
            found.addAll(todayIndex.suggest(prefix));
            found.sort(null);
            hashNames(hash, found.subList(0, Math.min(Trie.LIMIT, found.size())));
        }
        for (int n = 0; n < LOOKUPS; n++) {
            String query = misspell(rng, drawText(rng, today, names));
            if (rng.below(4) == 0) query = misspell(rng, query);
            var found = index.lookup(query);
            found.addAll(todayIndex.lookup(query));
            found.sort(null);
            hashNames(hash, found);
        }
        return hash.value();
    });
}
