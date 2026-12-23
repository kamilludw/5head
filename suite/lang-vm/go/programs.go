package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const loops = 1500

var (
	variableNames = []string{"a", "b", "c", "d"}
	counterNames  = []string{"i", "j"}
	helperNames   = []string{"first", "second"}
)

// primesProgram counts the primes below limit, limit - 1, ...: rounds limits.
var primesProgram = []functionNode{
	{"primes", []string{"limit", "rounds"}, []statement{
		setTo("total", number(0)),
		&whileStmt{isLess(number(0), variable("rounds")), []statement{
			addTo("total", &callExpr{"sieve", []expression{variable("limit")}}),
			addTo("limit", number(-1)),
			addTo("rounds", number(-1)),
		}},
		&returnStmt{variable("total")},
	}},
	{"sieve", []string{"limit"}, []statement{
		setTo("n", number(0)),
		&whileStmt{isLess(variable("n"), variable("limit")), []statement{
			&storeStmt{variable("n"), number(0)},
			addTo("n", number(1)),
		}},
		setTo("count", number(0)),
		setTo("n", number(2)),
		&whileStmt{isLess(variable("n"), variable("limit")), []statement{
			&ifStmt{condition: &notExpr{&loadExpr{variable("n")}}, then: []statement{
				addTo("count", number(1)),
				setTo("multiple", binary(mul, variable("n"), variable("n"))),
				&whileStmt{isLess(variable("multiple"), variable("limit")), []statement{
					&storeStmt{variable("multiple"), number(1)},
					addTo("multiple", variable("n")),
				}},
			}},
			addTo("n", number(1)),
		}},
		&returnStmt{variable("count")},
	}},
}

var fibProgram = []functionNode{
	{"fib", []string{"n"}, []statement{
		&ifStmt{condition: isLess(variable("n"), number(2)), then: []statement{&returnStmt{variable("n")}}},
		&returnStmt{binary(add,
			&callExpr{"fib", []expression{binary(sub, variable("n"), number(1))}},
			&callExpr{"fib", []expression{binary(sub, variable("n"), number(2))}},
		)},
	}},
}

// drawExpression draws an expression over variables; only with calls does it call the helpers.
func drawExpression(rng *lib.Rng, depth int, variables []string, calls bool) expression {
	if depth == 0 || rng.Below(4) == 0 {
		if rng.Below(3) == 0 {
			return number(rng.Below(2000) - 1000)
		}
		return variable(variables[rng.Below(len(variables))])
	}
	draw := func() expression { return drawExpression(rng, depth-1, variables, calls) }
	kind := rng.Below(12)
	switch {
	case kind == 0:
		return &loadExpr{draw()}
	case kind == 1:
		return &notExpr{draw()}
	case kind == 2 && calls:
		target := helperNames[rng.Below(2)]
		return &callExpr{target, []expression{draw(), draw()}}
	default:
		operation := add + int32(rng.Below(int(equal-add+1)))
		return binary(operation, draw(), draw())
	}
}

func drawStatements(rng *lib.Rng, count, nesting int, counters []string) []statement {
	var statements []statement
	for range count {
		statements = append(statements, drawStatement(rng, nesting, counters)...)
	}
	return statements
}

// drawStatement knows the counters of the loops around. A loop is two statements.
func drawStatement(rng *lib.Rng, nesting int, counters []string) []statement {
	variables := slices.Concat(variableNames, counters)
	kind := rng.Below(8)
	switch {
	case kind == 0:
		index := drawExpression(rng, 2, variables, true)
		return []statement{&storeStmt{index, drawExpression(rng, 2, variables, true)}}
	case kind <= 2 && nesting < 2:
		condition := drawExpression(rng, 2, variables, true)
		then := drawStatements(rng, 1+rng.Below(3), nesting+1, counters)
		return []statement{&ifStmt{condition, then, drawStatements(rng, rng.Below(3), nesting+1, counters)}}
	case kind == 3 && nesting < 2:
		counter := counterNames[nesting]
		condition := isLess(variable(counter), number(2+rng.Below(5)))
		body := drawStatements(rng, 1+rng.Below(3), nesting+1, slices.Concat(counters, []string{counter}))
		return []statement{setTo(counter, number(0)), &whileStmt{condition, append(body, addTo(counter, number(1)))}}
	default:
		name := variableNames[rng.Below(4)]
		return []statement{setTo(name, drawExpression(rng, 3, variables, true))}
	}
}

func drawHelper(rng *lib.Rng, name string) functionNode {
	parameters := []string{"x", "y"}
	condition := drawExpression(rng, 2, parameters, false)
	early := &returnStmt{drawExpression(rng, 3, parameters, false)}
	late := &returnStmt{drawExpression(rng, 3, parameters, false)}
	return functionNode{name, parameters, []statement{&ifStmt{condition: condition, then: []statement{early}}, late}}
}

func drawProgram(rng *lib.Rng) []functionNode {
	program := make([]functionNode, 1, 1+len(helperNames))
	for _, name := range helperNames {
		program = append(program, drawHelper(rng, name))
	}
	known := []string{"seed"}
	var body []statement
	for _, name := range variableNames {
		body = append(body, setTo(name, drawExpression(rng, 1, known, true)))
		known = append(known, name)
	}
	loop := drawStatements(rng, 4+rng.Below(4), 0, []string{"n"})
	body = append(body, setTo("n", number(0)))
	body = append(body, &whileStmt{isLess(variable("n"), number(loops)), append(loop, addTo("n", number(1)))})
	var mixed expression = variable(variableNames[0])
	for _, name := range variableNames[1:] {
		mixed = binary(xor, mixed, variable(name))
	}
	body = append(body, &returnStmt{binary(xor, mixed, &loadExpr{variable("a")})})
	program[0] = functionNode{"main", known[:1], body}
	return program
}
