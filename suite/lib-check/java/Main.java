import lib.Bench;
import lib.Hash;
import lib.Maths;
import lib.Pool;
import lib.Rng;

void main(String[] args) {
    Bench.run(args, i -> {
        var hash = new Hash();
        var rng = new Rng(i);
        for (int n = 0; n < 20_000; n++) {
            double x = (rng.nextFloat() - 0.5) * 40;
            hash.addFloat(Maths.sin(x));
            hash.addFloat(Maths.cos(x));
            hash.addFloat(Maths.exp(x));
            hash.addFloat(Maths.ln(Math.abs(x) + 1e-9));
        }
        var bytes = new byte[rng.below(1000)];
        for (int j = 0; j < bytes.length; j++) bytes[j] = (byte) rng.below(256);
        hash.addBytes(bytes);
        for (var screen : Pool.make(2000, i)) {
            screen.addTo(hash);
            for (int n : screen.hourlyImpressions()) hash.add(n);
        }
        return hash.value();
    });
}
