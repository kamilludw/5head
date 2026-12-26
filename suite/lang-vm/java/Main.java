import java.util.List;
import lib.Bench;
import lib.Hash;
import lib.Rng;
import vm.Compiler;
import vm.Function;
import vm.Machine;
import vm.Programs;

static final int GENERATED = 20;

static void compileAndRun(Hash hash, List<Function> program, int... args) {
    var code = Compiler.compile(program);
    var outcome = Machine.execute(code, args);
    for (int word : code) hash.add(word);
    hash.add(code.length);
    hash.add(outcome.result());
    hash.add(outcome.steps());
}

void main(String[] args) {
    Bench.run(args, i -> {
        var rng = new Rng(i);
        var hash = new Hash();
        compileAndRun(hash, Programs.PRIMES, 1000 + rng.below(25), 50);
        compileAndRun(hash, Programs.FIB, 20 + rng.below(3));
        for (int n = 0; n < GENERATED; n++) compileAndRun(hash, Programs.draw(rng), rng.below(1_000_000));
        return hash.value();
    });
}
