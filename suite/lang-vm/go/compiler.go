package main

import "log"

// openCall is an operand that waits for the address of a function.
type openCall struct {
	at     int
	target string
}

type compiler struct {
	code      []int32
	addresses map[string]int32
	calls     []openCall
	slots     map[string]int32
}

func compile(program []functionNode) []int32 {
	c := &compiler{addresses: map[string]int32{}}
	for i := range program {
		c.addFunction(&program[i])
	}
	for _, open := range c.calls {
		address, ok := c.addresses[open.target]
		if !ok {
			log.Fatalf("no function %s", open.target)
		}
		c.code[open.at] = address
	}
	return c.code
}

func (c *compiler) emit(words ...int32) { c.code = append(c.code, words...) }

func (c *compiler) addFunction(node *functionNode) {
	c.addresses[node.name] = int32(len(c.code))
	c.slots = map[string]int32{}
	for slot, parameter := range node.parameters {
		c.slots[parameter] = int32(slot)
	}
	c.emit(enter, 0)
	variableCount := len(c.code) - 1
	c.addStatements(node.body)
	c.emit(push, 0, ret)
	c.code[variableCount] = int32(len(c.slots) - len(node.parameters))
}

func (c *compiler) addStatements(statements []statement) {
	for _, s := range statements {
		c.addStatement(s)
	}
}

func (c *compiler) addStatement(s statement) {
	switch node := s.(type) {
	case *setStmt:
		c.addExpression(node.value)
		slot, ok := c.slots[node.name]
		if !ok {
			slot = int32(len(c.slots))
			c.slots[node.name] = slot
		}
		c.emit(set, slot)
	case *storeStmt:
		c.addExpression(node.index)
		c.addExpression(node.value)
		c.emit(store)
	case *ifStmt:
		c.addExpression(node.condition)
		toOtherwise := c.addJump(jumpIfZero)
		c.addStatements(node.then)
		if len(node.otherwise) == 0 {
			c.land(toOtherwise)
			return
		}
		toEnd := c.addJump(jump)
		c.land(toOtherwise)
		c.addStatements(node.otherwise)
		c.land(toEnd)
	case *whileStmt:
		start := int32(len(c.code))
		c.addExpression(node.condition)
		toEnd := c.addJump(jumpIfZero)
		c.addStatements(node.body)
		c.emit(jump, start)
		c.land(toEnd)
	case *returnStmt:
		c.addExpression(node.value)
		c.emit(ret)
	}
}

func (c *compiler) addExpression(e expression) {
	switch node := e.(type) {
	case number:
		c.emit(push, int32(node))
	case variable:
		slot, ok := c.slots[string(node)]
		if !ok {
			log.Fatalf("no variable %s", string(node))
		}
		c.emit(get, slot)
	case *loadExpr:
		c.addExpression(node.index)
		c.emit(load)
	case *notExpr:
		c.addExpression(node.operand)
		c.emit(not)
	case *callExpr:
		for _, arg := range node.args {
			c.addExpression(arg)
		}
		c.calls = append(c.calls, openCall{len(c.code) + 1, node.target})
		c.emit(call, 0, int32(len(node.args)))
	case *binaryExpr:
		c.addExpression(node.left)
		c.addExpression(node.right)
		c.emit(node.operation)
	}
}

// addJump returns where the address belongs; land fills it in.
func (c *compiler) addJump(opcode int32) int {
	c.emit(opcode, 0)
	return len(c.code) - 1
}

func (c *compiler) land(at int) { c.code[at] = int32(len(c.code)) }
