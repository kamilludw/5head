package vm;

import java.util.List;

public sealed interface Expression {
    record Number(int value) implements Expression {}

    record Variable(String name) implements Expression {}

    record Load(Expression index) implements Expression {}

    record Not(Expression operand) implements Expression {}

    record Call(String target, List<Expression> args) implements Expression {}

    /** @param operation from {@code ADD} to {@code EQUAL} */
    record Binary(int operation, Expression left, Expression right) implements Expression {}
}
