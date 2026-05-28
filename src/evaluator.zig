//! evaluator.zig
//!
//! Conceptually: the tree-walking evaluator that reduces Expr nodes to values.
//! Self-evaluating forms (numbers, strings, booleans, nil, lambdas, builtins)
//! return themselves.  Symbols are looked up in the environment.  Lists are
//! either special forms (quote, if, define, lambda, begin, set!, and, or,
//! cond, let) dispatched by name, or function-application calls.
//!
//! Why separate: the evaluator is the semantic core of the interpreter.
//! Keeping it isolated from I/O (main.zig), storage (environment.zig), and
//! built-in arithmetic (builtins.zig) makes the reduction rules easy to audit
//! and extend (e.g. adding tail-call optimisation or macros).
//!
//! Interactions: imports ast.zig (Expr, Lambda), environment.zig (Environment)
//! and calls into the Lambda.env pointer by casting *anyopaque → *Environment.
//! Never imports builtins.zig — built-ins reach the evaluator only through the
//! Environment that main.zig pre-populates via registerBuiltins.

const std     = @import("std");
const ast     = @import("ast.zig");
const env_mod = @import("environment.zig");

// ── public entry point ────────────────────────────────────────────────────────

pub fn eval(
    expr:      ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    return switch (expr) {
        // Self-evaluating
        .number, .string, .boolean, .nil,
        .void_val, .builtin, .lambda => expr,

        // Variable lookup
        .symbol => |s| env.get(s) orelse return error.UnboundVariable,

        // List: special form or function call
        .list => |items| blk: {
            if (items.len == 0) break :blk ast.Expr{ .nil = {} };
            break :blk evalList(items, env, allocator);
        },
    };
}

// ── list dispatch ─────────────────────────────────────────────────────────────

fn evalList(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    // Check head for a known special-form symbol
    switch (items[0]) {
        .symbol => |sym| {
            if (std.mem.eql(u8, sym, "quote"))  return evalQuote(items);
            if (std.mem.eql(u8, sym, "if"))     return evalIf(items, env, allocator);
            if (std.mem.eql(u8, sym, "define")) return evalDefine(items, env, allocator);
            if (std.mem.eql(u8, sym, "lambda")) return evalLambda(items, env, allocator);
            if (std.mem.eql(u8, sym, "begin"))  return evalBegin(items, env, allocator);
            if (std.mem.eql(u8, sym, "set!"))   return evalSet(items, env, allocator);
            if (std.mem.eql(u8, sym, "and"))    return evalAnd(items, env, allocator);
            if (std.mem.eql(u8, sym, "or"))     return evalOr(items, env, allocator);
            if (std.mem.eql(u8, sym, "cond"))   return evalCond(items, env, allocator);
            if (std.mem.eql(u8, sym, "let"))    return evalLet(items, env, allocator);
        },
        else => {},
    }

    // Regular application: evaluate operator then each operand
    const func = try eval(items[0], env, allocator);
    const args = try allocator.alloc(ast.Expr, items.len - 1);
    for (items[1..], 0..) |arg, i| args[i] = try eval(arg, env, allocator);
    return apply(func, args, allocator);
}

// ── special forms ─────────────────────────────────────────────────────────────

fn evalQuote(items: []const ast.Expr) anyerror!ast.Expr {
    if (items.len != 2) return error.WrongNumberOfArgs;
    return items[1];
}

fn evalIf(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (items.len < 3 or items.len > 4) return error.WrongNumberOfArgs;
    const cond = try eval(items[1], env, allocator);
    if (isTruthy(cond)) return eval(items[2], env, allocator);
    if (items.len == 4) return eval(items[3], env, allocator);
    return .void_val;
}

fn evalDefine(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (items.len < 3) return error.WrongNumberOfArgs;
    switch (items[1]) {
        // (define name value)
        .symbol => |name| {
            const value = try eval(items[2], env, allocator);
            try env.define(name, value);
            return .void_val;
        },
        // (define (fn-name params…) body…)  — shorthand for lambda
        .list => |header| {
            if (header.len == 0) return error.InvalidArgument;
            const fn_name = switch (header[0]) {
                .symbol => |s| s,
                else    => return error.TypeError,
            };
            const params = try extractParams(header[1..], allocator);
            const body   = try makeBody(items[2..], allocator);
            const lam    = try makeLambda(params, body, env, allocator);
            try env.define(fn_name, ast.Expr{ .lambda = lam });
            return .void_val;
        },
        else => return error.TypeError,
    }
}

fn evalLambda(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (items.len < 3) return error.WrongNumberOfArgs;
    const params = switch (items[1]) {
        .nil  => try allocator.alloc([]const u8, 0),
        .list => |pl| try extractParams(pl, allocator),
        else  => return error.TypeError,
    };
    const body = try makeBody(items[2..], allocator);
    const lam  = try makeLambda(params, body, env, allocator);
    return ast.Expr{ .lambda = lam };
}

fn evalBegin(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    // items[0] is the 'begin' symbol; body is items[1..]
    return evalSequence(items[1..], env, allocator);
}

fn evalSet(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (items.len != 3) return error.WrongNumberOfArgs;
    const name = switch (items[1]) {
        .symbol => |s| s,
        else    => return error.TypeError,
    };
    const value = try eval(items[2], env, allocator);
    if (!env.set(name, value)) return error.UnboundVariable;
    return .void_val;
}

fn evalAnd(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (items.len == 1) return ast.Expr{ .boolean = true };
    var last = ast.Expr{ .boolean = true };
    for (items[1..]) |item| {
        last = try eval(item, env, allocator);
        if (!isTruthy(last)) return ast.Expr{ .boolean = false };
    }
    return last;
}

fn evalOr(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (items.len == 1) return ast.Expr{ .boolean = false };
    for (items[1..]) |item| {
        const val = try eval(item, env, allocator);
        if (isTruthy(val)) return val;
    }
    return ast.Expr{ .boolean = false };
}

fn evalCond(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    for (items[1..]) |clause| {
        const parts = switch (clause) {
            .list => |p| p,
            else  => return error.TypeError,
        };
        if (parts.len == 0) return error.InvalidArgument;

        const is_else = switch (parts[0]) {
            .symbol => |s| std.mem.eql(u8, s, "else"),
            else    => false,
        };
        if (is_else) return evalSequence(parts[1..], env, allocator);

        const test_val = try eval(parts[0], env, allocator);
        if (isTruthy(test_val)) {
            if (parts.len == 1) return test_val;
            return evalSequence(parts[1..], env, allocator);
        }
    }
    return .void_val;
}

fn evalLet(
    items:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    // (let ((var val) …) body…)
    if (items.len < 3) return error.WrongNumberOfArgs;

    const child_ptr = try allocator.create(env_mod.Environment);
    child_ptr.* = env_mod.Environment.init(allocator, env);

    switch (items[1]) {
        .list => |bindings| {
            for (bindings) |binding| {
                const pair = switch (binding) {
                    .list => |p| p,
                    else  => return error.TypeError,
                };
                if (pair.len != 2) return error.InvalidArgument;
                const name  = switch (pair[0]) { .symbol => |s| s, else => return error.TypeError };
                const value = try eval(pair[1], env, allocator); // evaluate in outer env
                try child_ptr.define(name, value);
            }
        },
        .nil => {}, // (let () body) — no bindings
        else => return error.TypeError,
    }

    return evalSequence(items[2..], child_ptr, allocator);
}

// ── helpers ───────────────────────────────────────────────────────────────────

/// Evaluate a sequence of expressions, returning the last result.
fn evalSequence(
    exprs:     []const ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    if (exprs.len == 0) return .void_val;
    for (exprs[0 .. exprs.len - 1]) |e| _ = try eval(e, env, allocator);
    return eval(exprs[exprs.len - 1], env, allocator);
}

fn isTruthy(e: ast.Expr) bool {
    return switch (e) {
        .boolean => |b| b,
        .nil     => false,
        else     => true,
    };
}

fn extractParams(
    param_exprs: []const ast.Expr,
    allocator:   std.mem.Allocator,
) anyerror![]const []const u8 {
    const params = try allocator.alloc([]const u8, param_exprs.len);
    for (param_exprs, 0..) |p, i| {
        params[i] = switch (p) {
            .symbol => |s| s,
            else    => return error.TypeError,
        };
    }
    return params;
}

/// Wrap multiple body expressions in an implicit `begin`.
fn makeBody(
    body_exprs: []const ast.Expr,
    allocator:  std.mem.Allocator,
) anyerror!ast.Expr {
    if (body_exprs.len == 0) return error.WrongNumberOfArgs;
    if (body_exprs.len == 1) return body_exprs[0];
    const lst = try allocator.alloc(ast.Expr, body_exprs.len + 1);
    lst[0] = ast.Expr{ .symbol = "begin" };
    for (body_exprs, 1..) |b, i| lst[i] = b;
    return ast.Expr{ .list = lst };
}

fn makeLambda(
    params:    []const []const u8,
    body:      ast.Expr,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
) anyerror!*ast.Lambda {
    const body_ptr = try allocator.create(ast.Expr);
    body_ptr.* = body;
    const lam = try allocator.create(ast.Lambda);
    lam.* = .{
        .params = params,
        .body   = body_ptr,
        .env    = @ptrCast(env),
    };
    return lam;
}

fn apply(
    func:      ast.Expr,
    args:      []const ast.Expr,
    allocator: std.mem.Allocator,
) anyerror!ast.Expr {
    return switch (func) {
        .builtin => |b| b.func(args, allocator),

        .lambda => |lam| {
            if (args.len != lam.params.len) return error.WrongNumberOfArgs;
            // Recover the closed-over environment and create a child frame
            const closure_env: *env_mod.Environment = @ptrCast(@alignCast(lam.env));
            const call_env = try allocator.create(env_mod.Environment);
            call_env.* = env_mod.Environment.init(allocator, closure_env);
            for (lam.params, args) |param, arg| try call_env.define(param, arg);
            return eval(lam.body.*, call_env, allocator);
        },

        else => error.NotAProcedure,
    };
}
