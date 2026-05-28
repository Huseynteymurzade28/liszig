# ZigLisp

> A minimal, modular Lisp interpreter written in Zig.

![Language](https://img.shields.io/badge/language-Zig-orange)
![License](https://img.shields.io/badge/license-MIT-blue)

---

## Features

- **Lexer** — tokenises source text into `LPAREN`, `RPAREN`, `NUMBER`, `SYMBOL`, `STRING`, `#t`/`#f`, and `'quote` tokens
- **Parser** — builds an AST from tokens using a `union(enum)` tagged-union (`Expr`)
- **Evaluator** — tree-walking evaluator with special forms and tail-position return
- **Lexical scoping** — environments are hash-map frames linked by a parent pointer
- **Closures** — `lambda` captures its defining environment
- **Special forms** — `quote`, `if`, `define`, `lambda`, `begin`, `set!`, `and`, `or`, `cond`, `let`
- **Built-in procedures** — arithmetic, comparison, list operations, type predicates, I/O
- **Interactive REPL** — persistent global environment across iterations

---

## Getting Started

### Prerequisites

- [Zig](https://ziglang.org/download/) **0.16.0** or later

### Clone

```sh
git clone https://github.com/flear/ziglisp.git
cd ziglisp
```

### Build

```sh
zig build
```

The binary is placed at `zig-out/bin/ziglisp`.

### Run

```sh
zig build run
# or
./zig-out/bin/ziglisp
```

### Run a Lisp file

```sh
./zig-out/bin/ziglisp script.lisp
```

The interpreter reads the file, evaluates every top-level expression in order, prints results to stdout, then exits.

Example `hello.lisp`:

```scheme
(define (greet name)
  (display "Hello, ")
  (display name)
  (newline))

(greet "world")
```

```sh
$ ./zig-out/bin/ziglisp hello.lisp
Hello, world
```

---

## Usage

```
ZigLisp 0.1 — a minimal Lisp interpreter
Type a Lisp expression and press Enter.  Type 'exit' to quit.

> (+ 1 2)
3
> (define (square x) (* x x))
> (square 7)
49
> (define (fact n)
    (if (= n 0) 1 (* n (fact (- n 1)))))
> (fact 10)
3628800
> (define xs '(1 2 3 4 5))
> (car xs)
1
> (cdr xs)
(2 3 4 5)
> (map (lambda (x) (* x x)) xs)
  error: UnboundVariable          ; map not yet built in — use recursion
> (define (my-map f lst)
    (if (null? lst)
        '()
        (cons (f (car lst)) (my-map f (cdr lst)))))
> (my-map (lambda (x) (* x x)) xs)
(1 4 9 16 25)
> (let ((a 3) (b 4))
    (+ (* a a) (* b b)))
25
> exit
Goodbye!
```

---

## Project Structure

| File | Role |
|------|------|
| `src/token.zig` | `Token` and `TokenType` — shared types between lexer and parser |
| `src/lexer.zig` | Single-pass character scanner; produces a `[]Token` |
| `src/ast.zig` | `Expr` tagged union — the AST node and runtime value type |
| `src/parser.zig` | Recursive-descent parser; builds `[]Expr` from `[]Token` |
| `src/environment.zig` | `Environment` — linked hash-map frames for lexical scoping |
| `src/evaluator.zig` | Tree-walking evaluator; dispatches special forms and applies procedures |
| `src/builtins.zig` | All built-in procedures; registers them into the global environment |
| `src/main.zig` | REPL entry point; wires all modules together |
| `build.zig` | Zig build system configuration |

---

## Supported Built-ins

### Arithmetic

| Procedure | Example | Result |
|-----------|---------|--------|
| `(+ a b …)` | `(+ 1 2 3)` | `6` |
| `(- a b …)` | `(- 10 3)` | `7` |
| `(* a b …)` | `(* 2 3 4)` | `24` |
| `(/ a b …)` | `(/ 10 2)` | `5` |

### Comparison

| Procedure | Description |
|-----------|-------------|
| `(= a b …)` | Numeric equality |
| `(< a b …)` | Strictly less than |
| `(> a b …)` | Strictly greater than |
| `(<= a b …)` | Less than or equal |
| `(>= a b …)` | Greater than or equal |

### List Operations

| Procedure | Description |
|-----------|-------------|
| `(car lst)` | First element |
| `(cdr lst)` | All but the first element |
| `(cons x lst)` | Prepend `x` to `lst` |
| `(list a b …)` | Build a list from arguments |

### Predicates

| Procedure | Description |
|-----------|-------------|
| `(null? x)` | True if `x` is `()` |
| `(eq? a b)` | True if `a` and `b` are the same atom |
| `(pair? x)` | True if `x` is a non-empty list |
| `(number? x)` | True if `x` is a number |
| `(boolean? x)` | True if `x` is `#t` or `#f` |
| `(symbol? x)` | True if `x` is a symbol |
| `(string? x)` | True if `x` is a string |
| `(proc? x)` | True if `x` is a procedure |
| `(not x)` | Logical negation |

### Special Forms

| Form | Description |
|------|-------------|
| `(quote x)` / `'x` | Return `x` unevaluated |
| `(if test then else?)` | Conditional |
| `(define name val)` | Bind a variable |
| `(define (f p…) body…)` | Define a function |
| `(lambda (p…) body…)` | Create a closure |
| `(begin e…)` | Evaluate in sequence, return last |
| `(set! name val)` | Mutate an existing binding |
| `(and e…)` | Short-circuit conjunction |
| `(or e…)` | Short-circuit disjunction |
| `(cond (test body…) … (else body…))` | Multi-way conditional |
| `(let ((v e) …) body…)` | Local bindings |

### I/O

| Procedure | Description |
|-----------|-------------|
| `(display x)` | Print `x` without surrounding quotes |
| `(newline)` | Print a newline character |

---

## Roadmap

- [ ] Tail-call optimisation (TCO) — eliminate stack growth in tail position
- [ ] Proper tail calls in `cond` and `let`
- [ ] `define-syntax` / `syntax-rules` macro system
- [ ] `apply` and `map` as built-ins
- [ ] Numeric tower: exact integers, rationals
- [ ] String library: `string-length`, `substring`, `string-append`
- [ ] Port API: `open-input-file`, `read`, `write`
- [ ] Garbage collection / arena-per-expression to bound memory growth

---

## Contributing

Bug reports and pull requests are welcome.

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/tco`)
3. Commit your changes
4. Open a pull request describing what changed and why

Please keep each module focused: language changes go in `evaluator.zig` or `builtins.zig`; grammar changes go in `lexer.zig` or `parser.zig`.

---

## License

[MIT](LICENSE) © 2026 flear
