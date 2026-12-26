import java.util.List;
import java.util.Locale;
import lib.Bench;
import lib.Hash;
import lib.Pool;
import lib.Rng;
import lib.Screen;

static final int WIDTH = 1280;
static final int HEIGHT = 720;
static final Colour WHITE = new Colour(255, 255, 255, 255);
static final Colour GLASS = new Colour(255, 255, 255, 225);
static final Colour INK = new Colour(24, 26, 38, 255);
static final Colour RED = new Colour(214, 30, 48, 240);
static final Colour SHADOW = new Colour(0, 0, 0, 150);
static final List<String> PRODUCTS = List.of("UMBRELLA", "RAIN COAT", "BOOTS & CO", "SUN CREAM", "THERMOS", "EARBUDS", "SCARF", "LEMONADE");

static Colour drawColour(Rng rng, int alpha) {
    return new Colour(rng.below(256), rng.below(256), rng.below(256), alpha);
}

static Canvas drawScene(Rng rng, Screen screen) {
    // Arguments are evaluated from left to right, which is the order of the draws.
    var canvas = new Canvas(WIDTH, HEIGHT);
    canvas.fillGradient(drawColour(rng, 255), drawColour(rng, 255), rng.below(4), 1 + rng.below(3));
    for (int n = 0; n < 16; n++) {
        var circle = RoundedRect.circle(rng.below(WIDTH), rng.below(HEIGHT), 20 + rng.below(180));
        int alpha = 20 + rng.below(60);
        canvas.fillRect(circle, drawColour(rng, alpha));
    }
    String city = screen.city().toUpperCase(Locale.ROOT);
    canvas.drawText(66, 46, 8, city, SHADOW);
    canvas.drawText(60, 40, 8, city, WHITE);
    for (int n = 0; n < 3; n++) drawCard(canvas, rng, 60 + n * 400, 150 + rng.below(30));
    canvas.fillRect(new RoundedRect(40, 640, WIDTH - 80, 50, 12), SHADOW);
    String footer = screen.name().toUpperCase(Locale.ROOT) + " - " + screen.code() + " - OPEN " + screen.openHour() + "-" + screen.closeHour() + "!";
    canvas.drawText(60, 655, 3, footer, WHITE);
    return canvas;
}

static void drawCard(Canvas canvas, Rng rng, int x, int y) {
    int radius = 8 + rng.below(40);
    var accent = drawColour(rng, 255);
    canvas.dropShadow(new RoundedRect(x + 8, y + 12, 360, 420, radius), 6 + rng.below(12), SHADOW);
    canvas.fillRect(new RoundedRect(x, y, 360, 420, radius), GLASS);
    canvas.fillRect(new RoundedRect(x + 30, y + 90, 300, 160, 16), accent);
    canvas.drawText(x + 30, y + 40, 5, PRODUCTS.get(rng.below(8)), INK);
    canvas.drawText(x + 30, y + 280, 8, "€" + (1 + rng.below(99)) + "." + (10 + rng.below(90)), INK);
    canvas.drawText(x + 30, y + 365, 3, "ONLY " + (1 + rng.below(20)) + " LEFT", accent);
    canvas.fillRect(RoundedRect.circle(x + 325, y + 220, 55), RED);
    canvas.drawText(x + 279, y + 206, 4, "-" + (10 + rng.below(80)) + "%", WHITE);
}

void main(String[] args) {
    var pool = Pool.make(1000, 1);

    Bench.run(args, i -> {
        var rng = new Rng(i);
        var image = drawScene(rng, pool.get(rng.below(pool.size()))).shrink(800, 450);
        byte[] lines = image.scanlines();
        var hash = new Hash();
        hash.add(Checksums.adler32(lines, 1 + image.width * 4));
        hash.add(Checksums.crc32(lines));
        return hash.value();
    });
}
