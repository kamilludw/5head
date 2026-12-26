package vm;

import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import lib.Rng;
import vm.Expression.Binary;
import vm.Expression.Call;
import vm.Expression.Load;
import vm.Expression.Not;
import vm.Expression.Number;
import vm.Expression.Variable;
import vm.Statement.If;
import vm.Statement.Return;
import vm.Statement.Set;
import vm.Statement.Store;
import vm.Statement.While;

public final class Programs {
    private static final int LOOPS = 1500;

    private static final List<String> VARIABLES = List.of("a", "b", "c", "d");
    private static final List<String> COUNTERS = List.of("i", "j");
    private static final List<String> HELPERS = List.of("first", "second");

    /** How many primes are below {@code limit}, {@code limit - 1}, ...: {@code rounds} limits. */
    public static final List<Function> PRIMES = List.of(
            new Function("primes", List.of("limit", "rounds"), List.of(
                    new Set("total", new Number(0)),
                    new While(less(new Number(0), new Variable("rounds")), List.of(
                            addTo("total", new Call("sieve", List.of(new Variable("limit")))),
                            addTo("limit", new Number(-1)),
                            addTo("rounds", new Number(-1)))),
                    new Return(new Variable("total")))),
            new Function("sieve", List.of("limit"), List.of(
                    new Set("n", new Number(0)),
                    new While(less(new Variable("n"), new Variable("limit")), List.of(
                            new Store(new Variable("n"), new Number(0)),
                            addTo("n", new Number(1)))),
                    new Set("count", new Number(0)),
                    new Set("n", new Number(2)),
                    new While(less(new Variable("n"), new Variable("limit")), List.of(
                            new If(new Not(new Load(new Variable("n"))), List.of(
                                    addTo("count", new Number(1)),
                                    new Set("multiple", new Binary(Op.MUL, new Variable("n"), new Variable("n"))),
                                    new While(less(new Variable("multiple"), new Variable("limit")), List.of(
                                            new Store(new Variable("multiple"), new Number(1)),
                                            addTo("multiple", new Variable("n"))))), List.of()),
                            addTo("n", new Number(1)))),
                    new Return(new Variable("count")))));

    public static final List<Function> FIB = List.of(
            new Function("fib", List.of("n"), List.of(
                    new If(less(new Variable("n"), new Number(2)), List.of(new Return(new Variable("n"))), List.of()),
                    new Return(new Binary(Op.ADD, fibBefore(1), fibBefore(2))))));

    private Programs() {}

    public static List<Function> draw(Rng rng) {
        var first = drawHelper(rng, HELPERS.get(0));
        var second = drawHelper(rng, HELPERS.get(1));
        var body = new ArrayList<Statement>();
        var known = new ArrayList<>(List.of("seed"));
        for (var name : VARIABLES) {
            body.add(new Set(name, drawExpression(rng, 1, known, true)));
            known.add(name);
        }
        body.add(new Set("n", new Number(0)));
        var loop = drawStatements(rng, 4 + rng.below(4), 0, List.of("n"));
        loop.add(addTo("n", new Number(1)));
        body.add(new While(less(new Variable("n"), new Number(LOOPS)), loop));
        var mixed = VARIABLES.stream().<Expression>map(Variable::new).reduce((left, right) -> new Binary(Op.XOR, left, right)).orElseThrow();
        body.add(new Return(new Binary(Op.XOR, mixed, new Load(new Variable("a")))));
        return List.of(new Function("main", List.of("seed"), body), first, second);
    }

    private static Expression less(Expression left, Expression right) {
        return new Binary(Op.LESS, left, right);
    }

    private static Statement addTo(String name, Expression value) {
        return new Set(name, new Binary(Op.ADD, new Variable(name), value));
    }

    private static Expression fibBefore(int distance) {
        return new Call("fib", List.of(new Binary(Op.SUB, new Variable("n"), new Number(distance))));
    }

    private static Function drawHelper(Rng rng, String name) {
        var parameters = List.of("x", "y");
        return new Function(name, parameters, List.of(
                new If(drawExpression(rng, 2, parameters, false), List.of(new Return(drawExpression(rng, 3, parameters, false))), List.of()),
                new Return(drawExpression(rng, 3, parameters, false))));
    }

    /** Draws an expression over the variables; only with {@code calls} does it call the helpers. */
    private static Expression drawExpression(Rng rng, int depth, List<String> variables, boolean calls) {
        if (depth == 0 || rng.below(4) == 0) {
            return rng.below(3) == 0 ? new Number(rng.below(2000) - 1000) : new Variable(variables.get(rng.below(variables.size())));
        }
        int kind = rng.below(12);
        if (kind == 0) return new Load(drawExpression(rng, depth - 1, variables, calls));
        if (kind == 1) return new Not(drawExpression(rng, depth - 1, variables, calls));
        if (kind == 2 && calls) {
            var target = HELPERS.get(rng.below(2));
            return new Call(target, List.of(drawExpression(rng, depth - 1, variables, true), drawExpression(rng, depth - 1, variables, true)));
        }
        int operation = Op.ADD + rng.below(Op.EQUAL - Op.ADD + 1);
        return new Binary(operation, drawExpression(rng, depth - 1, variables, calls), drawExpression(rng, depth - 1, variables, calls));
    }

    private static List<Statement> drawStatements(Rng rng, int count, int nesting, List<String> counters) {
        var statements = new ArrayList<Statement>();
        for (int n = 0; n < count; n++) statements.addAll(drawStatement(rng, nesting, counters));
        return statements;
    }

    /**
     * A loop is two statements.
     *
     * @param counters those of the loops around
     */
    private static List<Statement> drawStatement(Rng rng, int nesting, List<String> counters) {
        var variables = concat(VARIABLES, counters);
        int kind = rng.below(8);
        if (kind == 0) return List.of(new Store(drawExpression(rng, 2, variables, true), drawExpression(rng, 2, variables, true)));
        if (kind > 3 || nesting == 2) {
            return List.of(new Set(VARIABLES.get(rng.below(4)), drawExpression(rng, 3, variables, true)));
        }
        if (kind < 3) {
            var condition = drawExpression(rng, 2, variables, true);
            var then = drawStatements(rng, 1 + rng.below(3), nesting + 1, counters);
            return List.of(new If(condition, then, drawStatements(rng, rng.below(3), nesting + 1, counters)));
        }
        var counter = COUNTERS.get(nesting);
        var condition = less(new Variable(counter), new Number(2 + rng.below(5)));
        var body = drawStatements(rng, 1 + rng.below(3), nesting + 1, concat(counters, List.of(counter)));
        body.add(addTo(counter, new Number(1)));
        return List.of(new Set(counter, new Number(0)), new While(condition, body));
    }

    private static List<String> concat(List<String> first, List<String> second) {
        return Stream.concat(first.stream(), second.stream()).toList();
    }
}
