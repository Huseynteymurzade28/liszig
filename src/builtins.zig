//! builtins.zig
//!
//! Conceptually: implements all built-in procedures that the evaluator can
//! dispatch to by name.  Built-ins receive fully-evaluated arguments and an
//! allocator; they return a new Expr or propagate an error.  Special forms
//! (if, define, lambda, begin, …) are NOT here — those live in evaluator.zig
//! because they control evaluation order of their sub-forms.
//!
//! Why separate: keeping built-in arithmetic and list logic out of the
//! evaluator prevents that module from growing without bound.  Adding a new
//! procedure means touching only this file and calling registerBuiltins once.
//!
//! Interactions: imports ast.zig (Expr, Builtin) and environment.zig
//! (Environment); called from main.zig via registerBuiltins to populate the
//! global frame before the REPL starts.

const std = @import("std");
const ast = @import("ast.zig");
const env_mod = @import("environment.zig");

/// Populate `env` with every built-in procedure.
pub fn registerBuiltins(env: *env_mod.Environment) !void {
    const table = [_]struct { name: []const u8, func: ast.BuiltinFn }{
        // arithmetic
        .{ .name = "+",       .func = builtinAdd },
        .{ .name = "-",       .func = builtinSub },
        .{ .name = "*",       .func = builtinMul },
        .{ .name = "/",       .func = builtinDiv },
        // numeric comparison
        .{ .name = "=",       .func = builtinNumEq },
        .{ .name = "<",       .func = builtinLt },
        .{ .name = ">",       .func = builtinGt },
        .{ .name = "<=",      .func = builtinLe },
        .{ .name = ">=",      .func = builtinGe },
        // boolean
        .{ .name = "not",     .func = builtinNot },
        // list
        .{ .name = "car",     .func = builtinCar },
        .{ .name = "cdr",     .func = builtinCdr },
        .{ .name = "cons",    .func = builtinCons },
        .{ .name = "list",    .func = builtinList },
        // predicates
        .{ .name = "null?",   .func = builtinIsNull },
        .{ .name = "eq?",     .func = builtinEq },
        .{ .name = "pair?",   .func = builtinIsPair },
        .{ .name = "number?", .func = builtinIsNumber },
        .{ .name = "boolean?",.func = builtinIsBoolean },
        .{ .name = "symbol?", .func = builtinIsSymbol },
        .{ .name = "string?", .func = builtinIsString },
        .{ .name = "proc?",   .func = builtinIsProc },
        // i/o
        .{ .name = "display", .func = builtinDisplay },
        .{ .name = "newline", .func = builtinNewline },
    };
    for (table) |e| {
        try env.define(e.name, ast.Expr{ .builtin = .{ .name = e.name, .func = e.func } });
    }
}

// ── i/o helpers ───────────────────────────────────────────────────────────────
// In Zig 0.16.0, std.io is replaced by std.Io.  Builtins that write to stdout
// obtain an Io instance from std.Options.debug_io, which is the same singleton
// that std.debug.print uses and is always available without needing to thread
// the main Io instance through the call stack.

fn stdoutWriter() std.Io.File.Writer {
    return std.Io.File.stdout().writerStreaming(std.Options.debug_io, &stdout_buf);
}

var stdout_buf: [4096]u8 = undefined;

// ── helpers ───────────────────────────────────────────────────────────────────

fn requireArity(args: []const ast.Expr, n: usize) !void {
    if (args.len != n) return error.WrongNumberOfArgs;
}

fn requireAtLeast(args: []const ast.Expr, n: usize) !void {
    if (args.len < n) return error.WrongNumberOfArgs;
}

fn asNumber(e: ast.Expr) !f64 {
    return switch (e) {
        .number => |n| n,
        else => error.TypeError,
    };
}

fn isTruthy(e: ast.Expr) bool {
    return switch (e) {
        .boolean => |b| b,
        .nil     => false,
        else     => true,
    };
}

// ── arithmetic ────────────────────────────────────────────────────────────────

fn builtinAdd(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    _ = allocator;
    var sum: f64 = 0;
    for (args) |a| sum += try asNumber(a);
    return .{ .number = sum };
}

fn builtinSub(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    _ = allocator;
    try requireAtLeast(args, 1);
    const first = try asNumber(args[0]);
    if (args.len == 1) return .{ .number = -first };
    var result = first;
    for (args[1..]) |a| result -= try asNumber(a);
    return .{ .number = result };
}

fn builtinMul(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    _ = allocator;
    var product: f64 = 1;
    for (args) |a| product *= try asNumber(a);
    return .{ .number = product };
}

fn builtinDiv(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    _ = allocator;
    try requireAtLeast(args, 1);
    const first = try asNumber(args[0]);
    if (args.len == 1) {
        if (first == 0) return error.DivisionByZero;
        return .{ .number = 1.0 / first };
    }
    var result = first;
    for (args[1..]) |a| {
        const n = try asNumber(a);
        if (n == 0) return error.DivisionByZero;
        result /= n;
    }
    return .{ .number = result };
}

// ── numeric comparison ────────────────────────────────────────────────────────

fn numericBinComp(
    args: []const ast.Expr,
    comptime op: fn (f64, f64) bool,
) anyerror!ast.Expr {
    try requireAtLeast(args, 2);
    var prev = try asNumber(args[0]);
    for (args[1..]) |a| {
        const n = try asNumber(a);
        if (!op(prev, n)) return ast.Expr{ .boolean = false };
        prev = n;
    }
    return ast.Expr{ .boolean = true };
}

fn opEq(a: f64, b: f64) bool { return a == b; }
fn opLt(a: f64, b: f64) bool { return a < b;  }
fn opGt(a: f64, b: f64) bool { return a > b;  }
fn opLe(a: f64, b: f64) bool { return a <= b; }
fn opGe(a: f64, b: f64) bool { return a >= b; }

fn builtinNumEq(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; return numericBinComp(args, opEq); }
fn builtinLt   (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; return numericBinComp(args, opLt); }
fn builtinGt   (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; return numericBinComp(args, opGt); }
fn builtinLe   (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; return numericBinComp(args, opLe); }
fn builtinGe   (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; return numericBinComp(args, opGe); }

fn builtinNot(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 1);
    return ast.Expr{ .boolean = !isTruthy(args[0]) };
}

// ── list operations ───────────────────────────────────────────────────────────

fn builtinCar(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 1);
    return switch (args[0]) {
        .list => |items| if (items.len > 0) items[0] else error.CarOfNil,
        else  => error.TypeError,
    };
}

fn builtinCdr(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    try requireArity(args, 1);
    switch (args[0]) {
        .list => |items| {
            if (items.len == 0) return error.CdrOfNil;
            if (items.len == 1) return .nil;
            const rest = try allocator.alloc(ast.Expr, items.len - 1);
            for (items[1..], 0..) |it, i| rest[i] = it;
            return ast.Expr{ .list = rest };
        },
        else => return error.TypeError,
    }
}

fn builtinCons(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    try requireArity(args, 2);
    switch (args[1]) {
        .nil => {
            const lst = try allocator.alloc(ast.Expr, 1);
            lst[0] = args[0];
            return ast.Expr{ .list = lst };
        },
        .list => |tail| {
            const lst = try allocator.alloc(ast.Expr, tail.len + 1);
            lst[0] = args[0];
            for (tail, 1..) |it, i| lst[i] = it;
            return ast.Expr{ .list = lst };
        },
        else => return error.TypeError,
    }
}

fn builtinList(args: []const ast.Expr, allocator: std.mem.Allocator) anyerror!ast.Expr {
    if (args.len == 0) return .nil;
    const lst = try allocator.alloc(ast.Expr, args.len);
    for (args, 0..) |a, i| lst[i] = a;
    return ast.Expr{ .list = lst };
}

// ── predicates ────────────────────────────────────────────────────────────────

fn builtinIsNull(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 1);
    const result = switch (args[0]) {
        .nil  => true,
        .list => |items| items.len == 0,
        else  => false,
    };
    return ast.Expr{ .boolean = result };
}

fn exprEq(a: ast.Expr, b: ast.Expr) bool {
    return switch (a) {
        .number  => |na| switch (b) { .number  => |nb| na == nb,                else => false },
        .boolean => |ba| switch (b) { .boolean => |bb| ba == bb,                else => false },
        .nil     =>      switch (b) { .nil     => true,                         else => false },
        .symbol  => |sa| switch (b) { .symbol  => |sb| std.mem.eql(u8, sa, sb), else => false },
        .string  => |sa| switch (b) { .string  => |sb| std.mem.eql(u8, sa, sb), else => false },
        else     => false,
    };
}

fn builtinEq(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 2);
    return ast.Expr{ .boolean = exprEq(args[0], args[1]) };
}

fn builtinIsPair(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 1);
    const result = switch (args[0]) { .list => |items| items.len > 0, else => false };
    return ast.Expr{ .boolean = result };
}

fn builtinIsNumber (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; try requireArity(args, 1); return ast.Expr{ .boolean = switch (args[0]) { .number  => true, else => false } }; }
fn builtinIsBoolean(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; try requireArity(args, 1); return ast.Expr{ .boolean = switch (args[0]) { .boolean => true, else => false } }; }
fn builtinIsSymbol (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; try requireArity(args, 1); return ast.Expr{ .boolean = switch (args[0]) { .symbol  => true, else => false } }; }
fn builtinIsString (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr { _ = al; try requireArity(args, 1); return ast.Expr{ .boolean = switch (args[0]) { .string  => true, else => false } }; }
fn builtinIsProc   (args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 1);
    const result = switch (args[0]) { .lambda => true, .builtin => true, else => false };
    return ast.Expr{ .boolean = result };
}

// ── i/o ───────────────────────────────────────────────────────────────────────

fn builtinDisplay(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 1);
    var sw = stdoutWriter();
    const w = &sw.interface;
    switch (args[0]) {
        // display prints strings without surrounding quotes
        .string => |s| try w.writeAll(s),
        else    => try args[0].display(w),
    }
    try sw.flush();
    return .void_val;
}

fn builtinNewline(args: []const ast.Expr, al: std.mem.Allocator) anyerror!ast.Expr {
    _ = al;
    try requireArity(args, 0);
    var sw = stdoutWriter();
    try sw.interface.writeByte('\n');
    try sw.flush();
    return .void_val;
}
