package main

const (
	push int32 = iota
	get
	set
	load
	store
	add
	sub
	mul
	div
	rem
	and
	or
	xor
	shl
	shr
	less
	equal
	not
	jump
	jumpIfZero
	call
	enter
	ret
)

type expression interface{ isExpression() }

type (
	number   int32
	variable string
	loadExpr struct{ index expression }
	notExpr  struct{ operand expression }
	callExpr struct {
		target string
		args   []expression
	}
	// binaryExpr has an opcode from add to equal.
	binaryExpr struct {
		operation   int32
		left, right expression
	}
)

func (number) isExpression()      {}
func (variable) isExpression()    {}
func (*loadExpr) isExpression()   {}
func (*notExpr) isExpression()    {}
func (*callExpr) isExpression()   {}
func (*binaryExpr) isExpression() {}

type statement interface{ isStatement() }

type (
	setStmt struct {
		name  string
		value expression
	}
	storeStmt struct{ index, value expression }
	ifStmt    struct {
		condition       expression
		then, otherwise []statement
	}
	whileStmt struct {
		condition expression
		body      []statement
	}
	returnStmt struct{ value expression }
)

func (*setStmt) isStatement()    {}
func (*storeStmt) isStatement()  {}
func (*ifStmt) isStatement()     {}
func (*whileStmt) isStatement()  {}
func (*returnStmt) isStatement() {}

type functionNode struct {
	name       string
	parameters []string
	body       []statement
}

func binary(operation int32, left, right expression) expression {
	return &binaryExpr{operation, left, right}
}

func isLess(left, right expression) expression { return binary(less, left, right) }

func setTo(name string, value expression) statement { return &setStmt{name, value} }

func addTo(name string, value expression) statement {
	return &setStmt{name, binary(add, variable(name), value)}
}
