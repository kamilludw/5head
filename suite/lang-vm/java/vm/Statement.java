package vm;

import java.util.List;

public sealed interface Statement {
    record Set(String name, Expression value) implements Statement {}

    record Store(Expression index, Expression value) implements Statement {}

    record If(Expression condition, List<Statement> then, List<Statement> otherwise) implements Statement {}

    record While(Expression condition, List<Statement> body) implements Statement {}

    record Return(Expression value) implements Statement {}
}
