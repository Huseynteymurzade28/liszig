//! main.zig
//!
//! Conceptually: the program entry point.  If a file argument is provided
//! (`ziglisp script.lisp`) the file is read, evaluated, and the process exits.
//! With no arguments the interactive REPL starts.  Either way the pipeline is
//! the same: lexer → parser → evaluator with a shared global Environment.
//!
//! Why separate: main.zig owns the program lifecycle (allocator, I/O, loop)
//! while keeping every other concern behind module boundaries.
//!
//! Interactions: imports all other modules; creates the global Environment,
//! calls builtins.registerBuiltins, then dispatches to runFile or runRepl.
//!
//! NOTE: In Zig 0.16.0 std.io was replaced by std.Io.  I/O is obtained via
//! `std.process.Init` which the runtime passes to main automatically.

const std       = @import("std");
const lexer_mod = @import("lexer.zig");
const parser_mod= @import("parser.zig");
const ast       = @import("ast.zig");
const evaluator = @import("evaluator.zig");
const env_mod   = @import("environment.zig");
const builtins  = @import("builtins.zig");

// ── shared helpers ────────────────────────────────────────────────────────────

/// Evaluate all expressions in `source`, writing results/errors to `w`.
/// Returns true if execution should continue, false on fatal error.
fn evalSource(
    source:    []const u8,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
    w:         *std.Io.Writer,
    filename:  []const u8,
) !void {
    const tokens = lexer_mod.tokenize(source, allocator) catch |err| {
        try w.print("{s}: lex error: {s}\n", .{ filename, @errorName(err) });
        return;
    };
    const exprs = parser_mod.parse(tokens, allocator) catch |err| {
        try w.print("{s}: parse error: {s}\n", .{ filename, @errorName(err) });
        return;
    };
    for (exprs) |expr| {
        _ = evaluator.eval(expr, env, allocator) catch |err| {
            try w.print("{s}: error: {s}\n", .{ filename, @errorName(err) });
        };
    }
}

/// Read characters from `r` into `buf` until '\n' or EOF.
/// Returns a slice of `buf` without the newline, or null on immediate EOF.
fn readLine(r: *std.Io.Reader, buf: []u8) !?[]u8 {
    var pos: usize = 0;
    var byte: [1]u8 = undefined;
    while (pos < buf.len) {
        const n = try r.readSliceShort(&byte);
        if (n == 0) {
            if (pos == 0) return null;
            break;
        }
        if (byte[0] == '\n') break;
        buf[pos] = byte[0];
        pos += 1;
    }
    return buf[0..pos];
}

// ── file execution ────────────────────────────────────────────────────────────

fn runFile(
    path:      [:0]const u8,
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
    io:        std.Io,
) !void {
    var out_buf: [4096]u8 = undefined;
    var sw = std.Io.File.stdout().writerStreaming(io, &out_buf);
    const w = &sw.interface;

    // Read the whole file into a heap buffer.
    const cwd = std.Io.Dir.cwd();
    const file = cwd.openFile(io, path, .{}) catch |err| {
        try w.print("error: cannot open '{s}': {s}\n", .{ path, @errorName(err) });
        try sw.flush();
        return;
    };

    var fr_buf: [4096]u8 = undefined;
    var fr = file.readerStreaming(io, &fr_buf);

    // Slurp entire file
    var contents: std.ArrayList(u8) = .empty;
    defer contents.deinit(allocator);
    while (true) {
        var chunk: [4096]u8 = undefined;
        const n = fr.interface.readSliceShort(&chunk) catch break;
        if (n == 0) break;
        try contents.appendSlice(allocator, chunk[0..n]);
    }

    try evalSource(contents.items, env, allocator, w, path);
    try sw.flush();
}

// ── REPL ──────────────────────────────────────────────────────────────────────

fn runRepl(
    env:       *env_mod.Environment,
    allocator: std.mem.Allocator,
    io:        std.Io,
) !void {
    var out_buf: [8192]u8 = undefined;
    var in_buf:  [4096]u8 = undefined;

    var sw = std.Io.File.stdout().writerStreaming(io, &out_buf);
    const w = &sw.interface;
    var sr = std.Io.File.stdin().readerStreaming(io, &in_buf);
    const r = &sr.interface;

    try w.writeAll(
        \\ZigLisp 0.1 — a minimal Lisp interpreter
        \\Type a Lisp expression and press Enter.  Type 'exit' to quit.
        \\
        \\
    );
    try sw.flush();

    var line_buf: [8192]u8 = undefined;

    while (true) {
        try w.writeAll("> ");
        try sw.flush();

        const maybe_line = readLine(r, &line_buf) catch |err| {
            try w.print("  read error: {s}\n", .{@errorName(err)});
            try sw.flush();
            continue;
        };
        const raw  = maybe_line orelse break;
        const line = std.mem.trim(u8, raw, " \t\r");

        if (line.len == 0) continue;
        if (std.mem.eql(u8, line, "exit") or std.mem.eql(u8, line, "(exit)")) break;

        const tokens = lexer_mod.tokenize(line, allocator) catch |err| {
            try w.print("  lex error: {s}\n", .{@errorName(err)});
            try sw.flush();
            continue;
        };
        const exprs = parser_mod.parse(tokens, allocator) catch |err| {
            try w.print("  parse error: {s}\n", .{@errorName(err)});
            try sw.flush();
            continue;
        };
        for (exprs) |expr| {
            const result = evaluator.eval(expr, env, allocator) catch |err| {
                try w.print("  error: {s}\n", .{@errorName(err)});
                try sw.flush();
                continue;
            };
            switch (result) {
                .void_val => {},
                else => {
                    try result.display(w);
                    try w.writeByte('\n');
                },
            }
        }
        try sw.flush();
    }

    try w.writeAll("\nGoodbye!\n");
    try sw.flush();
}

// ── entry point ───────────────────────────────────────────────────────────────

pub fn main(init: std.process.Init) !void {
    var arena     = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const allocator = arena.allocator();
    const io        = init.io;

    var global_env = env_mod.Environment.init(allocator, null);
    try builtins.registerBuiltins(&global_env);

    // Check for a file argument: ziglisp [script.lisp]
    var args_it = std.process.Args.Iterator.init(init.minimal.args);
    _ = args_it.skip(); // skip argv[0] (the executable name)

    if (args_it.next()) |path| {
        try runFile(path, &global_env, allocator, io);
    } else {
        try runRepl(&global_env, allocator, io);
    }
}
