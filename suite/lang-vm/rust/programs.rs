use lib::Rng;

use crate::language::Expression::{Call, Load, Not, Number, Variable};
use crate::language::Statement::{If, Return, Set, Store, While};
use crate::language::*;

const LOOPS: i32 = 1500;
const VARIABLES: [&str; 4] = ["a", "b", "c", "d"];
const COUNTERS: [&str; 2] = ["i", "j"];
const HELPERS: [&str; 2] = ["first", "second"];

/// How many primes are below `limit`, `limit - 1`, ...: `rounds` limits.
pub fn primes() -> Vec<FunctionNode> {
    let v = Variable;
    let main = vec![
        Set("total", Number(0)),
        While(
            less(Number(0), v("rounds")),
            vec![add("total", Call("sieve", vec![v("limit")])), add("limit", Number(-1)), add("rounds", Number(-1))],
        ),
        Return(v("total")),
    ];
    let mark_multiples = While(
        less(v("multiple"), v("limit")),
        vec![Store { index: v("multiple"), value: Number(1) }, add("multiple", v("n"))],
    );
    let sieve = vec![
        Set("n", Number(0)),
        While(less(v("n"), v("limit")), vec![Store { index: v("n"), value: Number(0) }, add("n", Number(1))]),
        Set("count", Number(0)),
        Set("n", Number(2)),
        While(
            less(v("n"), v("limit")),
            vec![
                If {
                    condition: Not(Box::new(Load(Box::new(v("n"))))),
                    then: vec![add("count", Number(1)), Set("multiple", binary(MUL, v("n"), v("n"))), mark_multiples],
                    otherwise: vec![],
                },
                add("n", Number(1)),
            ],
        ),
        Return(v("count")),
    ];
    vec![
        FunctionNode { name: "primes", parameters: vec!["limit", "rounds"], body: main },
        FunctionNode { name: "sieve", parameters: vec!["limit"], body: sieve },
    ]
}

pub fn fib() -> Vec<FunctionNode> {
    let before = |distance| Call("fib", vec![binary(SUB, Variable("n"), Number(distance))]);
    let body = vec![
        If { condition: less(Variable("n"), Number(2)), then: vec![Return(Variable("n"))], otherwise: vec![] },
        Return(binary(ADD, before(1), before(2))),
    ];
    vec![FunctionNode { name: "fib", parameters: vec!["n"], body }]
}

/// Draws expressions over `variables`; only with `calls` does it call the helpers.
fn draw_expression(rng: &mut Rng, depth: u32, variables: &[&'static str], calls: bool) -> Expression {
    if depth == 0 || rng.below(4) == 0 {
        if rng.below(3) == 0 {
            return Number(rng.below(2000) as i32 - 1000);
        }
        return Variable(variables[rng.below(variables.len() as u32) as usize]);
    }
    let kind = rng.below(12);
    let draw = |rng: &mut Rng| draw_expression(rng, depth - 1, variables, calls);
    match kind {
        0 => Load(Box::new(draw(rng))),
        1 => Not(Box::new(draw(rng))),
        2 if calls => Call(HELPERS[rng.below(2) as usize], vec![draw(rng), draw(rng)]),
        _ => binary(ADD + rng.below((EQUAL - ADD + 1) as u32) as i32, draw(rng), draw(rng)),
    }
}

fn draw_statements(rng: &mut Rng, count: u32, nesting: usize, counters: &[&'static str]) -> Vec<Statement> {
    (0..count).flat_map(|_| draw_statement(rng, nesting, counters)).collect()
}

/// `counters` are those of the loops around. A loop is two statements.
fn draw_statement(rng: &mut Rng, nesting: usize, counters: &[&'static str]) -> Vec<Statement> {
    let variables = [&VARIABLES, counters].concat();
    match rng.below(8) {
        0 => {
            let index = draw_expression(rng, 2, &variables, true);
            vec![Store { index, value: draw_expression(rng, 2, &variables, true) }]
        }
        1 | 2 if nesting < 2 => {
            let condition = draw_expression(rng, 2, &variables, true);
            let then_count = 1 + rng.below(3);
            let then = draw_statements(rng, then_count, nesting + 1, counters);
            let otherwise_count = rng.below(3);
            vec![If { condition, then, otherwise: draw_statements(rng, otherwise_count, nesting + 1, counters) }]
        }
        3 if nesting < 2 => {
            let counter = COUNTERS[nesting];
            let condition = less(Variable(counter), Number(2 + rng.below(5) as i32));
            let count = 1 + rng.below(3);
            let mut body = draw_statements(rng, count, nesting + 1, &[counters, &[counter]].concat());
            body.push(add(counter, Number(1)));
            vec![Set(counter, Number(0)), While(condition, body)]
        }
        _ => {
            let name = VARIABLES[rng.below(4) as usize];
            vec![Set(name, draw_expression(rng, 3, &variables, true))]
        }
    }
}

fn draw_helper(rng: &mut Rng, name: &'static str) -> FunctionNode {
    let parameters = vec!["x", "y"];
    let condition = draw_expression(rng, 2, &parameters, false);
    let early = Return(draw_expression(rng, 3, &parameters, false));
    let late = Return(draw_expression(rng, 3, &parameters, false));
    let body = vec![If { condition, then: vec![early], otherwise: vec![] }, late];
    FunctionNode { name, parameters, body }
}

pub fn draw_program(rng: &mut Rng) -> Vec<FunctionNode> {
    let [first, second] = HELPERS.map(|name| draw_helper(rng, name));
    let mut known = vec!["seed"];
    let mut body = Vec::new();
    for name in VARIABLES {
        body.push(Set(name, draw_expression(rng, 1, &known, true)));
        known.push(name);
    }
    let count = 4 + rng.below(4);
    let mut main_loop = draw_statements(rng, count, 0, &["n"]);
    main_loop.push(add("n", Number(1)));
    body.push(Set("n", Number(0)));
    body.push(While(less(Variable("n"), Number(LOOPS)), main_loop));
    let [a, b, c, d] = VARIABLES.map(Variable);
    let mixed = binary(XOR, binary(XOR, binary(XOR, a, b), c), d);
    body.push(Return(binary(XOR, mixed, Load(Box::new(Variable("a"))))));
    vec![FunctionNode { name: "main", parameters: vec!["seed"], body }, first, second]
}
