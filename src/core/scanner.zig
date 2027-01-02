//! NetScanner's scanning engine: host discovery and port scanning.
//!
//! Everything here runs without root privileges. Host discovery pairs a
//! fast TCP-connect sweep with multicast service discovery (mDNS and
//! SSDP) and an ARP-table harvest, because many LAN devices (phones,
//! tablets, printers) silently drop TCP packets yet still answer
//! service discovery, or at least ARP. A slower one-ping-per-host sweep
//! remains available as a fallback.

const std = @import("std");
const builtin = @import("builtin");
const Thread = std.Thread;
const utils = @import("utils.zig");
const c_bindings = @import("bindings");
const oui = @import("oui.zig");
const ports = @import("ports.zig");
const resolver = @import("resolver.zig");
const progress = @import("progress.zig");
const rtt = @import("rtt.zig");
const multicast = @import("multicast.zig");
const kind = @import("kind.zig");
const events = @import("events.zig");
const connects = @import("connects.zig");
const neighbor_table = @import("neighbor_table.zig");
const default_route = @import("default_route.zig");
const reach = @import("reach.zig");

/// Cap for one discovery connect attempt, in milliseconds. Bounds
/// discovery probes, so filtered hosts cost little.
/// Windows used to need 3000 here: it retried a refused connect for
/// about 2s before reporting it. src/c/tcp_probe.c now turns those
/// retries off, so refusals arrive in milliseconds on every OS.
const CONNECT_TIMEOUT_MS: u32 = 500;
/// Cap for one port-scan connect attempt, in milliseconds: where the
/// learned timeout starts, and the most it can grow to. An open port
/// answers quickly on a LAN, and closed-vs-filtered both mean "not
/// open" and stay silent, so a short wait only costs accuracy against
/// unusually slow hosts -- never against the common case. Do not raise
/// it without remeasuring large filtered ranges.
const PORT_TIMEOUT_MS: u32 = 500;
/// The least a learned port-scan timeout waits, in milliseconds. LAN
/// hosts answer in a few milliseconds, and in about 20 even under a
/// full scan's load, so this leaves ample headroom; it is also nmap's
/// default minimum (--min-rtt-timeout).
const PORT_TIMEOUT_FLOOR_MS: u32 = 100;
/// The least a learned port-scan timeout waits beyond the host's
/// smoothed round trip, in milliseconds (see RttEstimator.headroom_ms).
/// A distant host refusing closed ports answers in a tight band (about
/// 165-195ms for scanme.nmap.org in #71's measurements), and with no
/// more room than the band's own variation, 5-30% of the refusals
/// missed the wait and paid a second try that found nothing. 40ms
/// clears that band, and still lets two tries fit in PORT_TIMEOUT_MS
/// up to a 210ms round trip. Below a 60ms srtt the headroom cannot
/// lift the wait past the floor, so LAN scans are untouched.
const PORT_TIMEOUT_HEADROOM_MS: u32 = 40;
comptime {
    // PortScan.firstTry retries a learned wait only when two tries fit in one
    // full wait, so the floor must leave room for that.
    std.debug.assert(2 * PORT_TIMEOUT_FLOOR_MS <= PORT_TIMEOUT_MS);
}

// ---------------------------------------------------------------------------
// What every part of a scan shares: where output goes, how progress is
// reported, and whether to stop early.
// ---------------------------------------------------------------------------

/// What every scan, of ports or of a subnet, takes from its caller: how
/// results come out, who shows its progress, and how to stop it.
pub const RunOptions = struct {
    /// Print each result as it is found (an open port, a host), plus
    /// --json `progress` events. Off, the closing summary is the only
    /// listing: the CLI turns it off for its status line. Tests turn it
    /// off too: test binaries running under `zig build test` speak the
    /// build protocol over stdout, and stray writes hang the runner.
    stream_results: bool = true,
    /// Emit one JSON object per line (`--json`) instead of the
    /// human-readable text, for programs that drive `ns`.
    json: bool = false,
    /// Counts the scan's progress and what it found for whoever shows
    /// it. Optional: the scan keeps its own otherwise.
    tracker: ?*progress.Tracker = null,
    /// Shows `tracker` while the scan runs (the CLI's status line). It
    /// is down again before any results print.
    display: ?progress.Display = null,
    /// Set (from a Ctrl+C handler, say) to stop early: no new work
    /// starts, and what was found so far is reported.
    cancel: ?*const std.atomic.Value(bool) = null,
};

/// One scan's reporting and control, handed to every worker by value.
/// Holds only pointers and plain values, all of which outlive the
/// workers (they are joined before the scan returns).
const Run = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    /// Serializes everything the scan prints, so lines never interleave.
    stdout_mutex: *std.Io.Mutex,
    tracker: *progress.Tracker,
    /// Print results as they are found, plus --json progress events.
    stream: bool,
    json: bool,
    display: ?progress.Display,
    cancel: ?*const std.atomic.Value(bool),
    /// Asked for the neighbor table instead of the kernel
    /// (`--neighbor-table=parent`); null reads it directly.
    neighbor_parent: ?*neighbor_table.Parent,

    /// `own_tracker` counts when the caller passes no tracker of its own.
    fn init(
        allocator: std.mem.Allocator,
        io: std.Io,
        stdout_mutex: *std.Io.Mutex,
        own_tracker: *progress.Tracker,
        options: RunOptions,
        neighbor_parent: ?*neighbor_table.Parent,
    ) Run {
        return .{
            .io = io,
            .allocator = allocator,
            .stdout_mutex = stdout_mutex,
            .tracker = options.tracker orelse own_tracker,
            .stream = options.stream_results,
            .json = options.json,
            .display = options.display,
            .cancel = options.cancel,
            .neighbor_parent = neighbor_parent,
        };
    }

    /// True once the caller asked the scan to stop. Worker pools check
    /// it before taking the next unit of work; work in flight finishes.
    fn stopRequested(self: Run) bool {
        const flag = self.cancel orelse return false;
        return flag.load(.monotonic);
    }

    fn startPhase(self: Run, phase: progress.Phase, total: usize) void {
        self.tracker.startPhase(self.io, phase, total);
    }

    fn addFound(self: Run) void {
        self.tracker.addFound();
    }

    /// Count one finished unit of the current phase. With --json and
    /// streaming on, print `{"type":"progress","phase":...,"done":N,
    /// "total":M}` whenever that moves the whole percentage.
    fn advance(self: Run) void {
        if (!self.tracker.advance() or !(self.json and self.stream)) return;
        self.stdout_mutex.lockUncancelable(self.io);
        defer self.stdout_mutex.unlock(self.io);
        const done = self.tracker.claim() orelse return;
        const phase = self.tracker.phase orelse return;
        events.Event.printLocked(.{ .progress = .{ .phase = phase, .done = done, .total = self.tracker.total } }, self.io);
    }

    /// The display may draw from now on: the scan's header is out.
    fn beginDisplay(self: Run) void {
        if (self.display) |d| d.begin();
    }

    /// The display clears for good: results print next. Idempotent.
    fn endDisplay(self: Run) void {
        if (self.display) |d| d.end();
    }
};

/// Appended to a text summary's closing line after the scan was stopped
/// early, so partial results never pass for a complete scan.
pub fn interruptedNote(stopped: bool) []const u8 {
    return if (stopped) ", interrupted" else "";
}

/// Call `context.each(index)` for every index below `count`, on up to
/// `max_threads` threads that each take the next index until none is
/// left or the scan is asked to stop, and return once all are done.
/// When no thread can be had, this one does the work.
fn forEachParallel(run: Run, comptime max_threads: usize, count: usize, context: anytype) void {
    const Pool = struct {
        run: Run,
        count: usize,
        context: @TypeOf(context),
        next: std.atomic.Value(usize) = .init(0),

        fn work(pool: *@This()) void {
            while (!pool.run.stopRequested()) {
                const index = pool.next.fetchAdd(1, .monotonic);
                if (index >= pool.count) break;
                pool.context.each(index);
            }
        }
    };
    var pool: Pool = .{ .run = run, .count = count, .context = context };
    var threads: [max_threads]Thread = undefined;
    var started: usize = 0;
    while (started < @min(count, max_threads)) : (started += 1) {
        threads[started] = Thread.spawn(.{}, Pool.work, .{&pool}) catch break;
    }
    if (started == 0) Pool.work(&pool);
    for (threads[0..started]) |thread| thread.join();
}

// ---------------------------------------------------------------------------
// Port scanning: try every TCP port in a range on one IP.
// ---------------------------------------------------------------------------

pub const ScanOptions = struct {
    /// Per-probe wait cap in milliseconds, fixed for the whole scan.
    /// Null learns it from the host's own answers instead (see
    /// PortScan.firstTry). Exposed as `ns -p ... --timeout <ms>` for
    /// unusually slow networks, or to pin the wait exactly.
    timeout_ms: ?u16 = null,
    /// Streamed results are "Open port: N (name)" lines, or `port`
    /// events with --json; progress counts in phase `ports`, and the
    /// display is down again by the time scanPorts returns.
    run: RunOptions = .{},
};

/// Scan start_port..end_port (inclusive) on one IP and return the
/// open ports, sorted ascending. Callers pass start_port <= end_port
/// (the CLI swaps reversed ranges itself); anything else is
/// error.InvalidPortRange.
///
/// Many connects stay in flight at once (connects.run), as many as the
/// host keeps answering promptly: no thread per port, no sleeps, no
/// per-port stderr. The ports most often found open go first (see
/// PortScan.nextFirstPort). A second pass then retries the ports a
/// learned wait left unanswered, and a third the ones still silent
/// when the second showed the host had been losing probes (see
/// PortScan.needsThirdPass). Only open ports print, and only when
/// options.run.stream_results is set; closed and filtered both mean "not
/// open" and stay silent either way. A stop request (options.run.cancel)
/// keeps new ports from being probed, and the open ports found so far
/// come back.
pub fn scanPorts(
    allocator: std.mem.Allocator,
    io: std.Io,
    ip_address: [4]u8,
    start_port: u16,
    end_port: u16,
    options: ScanOptions,
) !std.ArrayList(u16) {
    if (start_port > end_port) return error.InvalidPortRange;
    const total: usize = @as(usize, end_port) - start_port + 1;

    var stdout_mutex: std.Io.Mutex = .init;
    var own_tracker: progress.Tracker = .{};
    const run: Run = .init(allocator, io, &stdout_mutex, &own_tracker, options.run, null);

    var scan: PortScan = .{
        .run = run,
        .ip = ip_address,
        .next_port = start_port,
        .start = start_port,
        .end = end_port,
        .fixed_ms = options.timeout_ms,
        .estimator = .init(PORT_TIMEOUT_FLOOR_MS, PORT_TIMEOUT_HEADROOM_MS, PORT_TIMEOUT_MS),
    };
    defer scan.retries.deinit(allocator);
    errdefer scan.open_ports.deinit(allocator);
    // Room for every port up front, so deferring one never fails
    // halfway through a scan.
    if (options.timeout_ms == null) try scan.retries.ensureTotalCapacity(allocator, total);

    run.startPhase(.ports, total);
    // A port scan prints no header, so the display can start at once.
    // The caller prints the results, once it is down again.
    run.beginDisplay();
    defer run.endDisplay();

    // First every port gets one try; then the ports a learned wait
    // left unanswered get their second (see PortScan.firstTry).
    try connects.run(PortProbe, allocator, io, &scan, .adaptive);
    scan.pass = .retry;
    try connects.run(PortProbe, allocator, io, &scan, .adaptive);
    if (scan.needsThirdPass()) {
        scan.pass = .third;
        try connects.run(PortProbe, allocator, io, &scan, .pool);
    }
    if (scan.unanswered < PortScan.SILENCE and !run.stopRequested()) scan.explainSilence();

    std.mem.sort(u16, scan.open_ports.items, {}, u16LessThan);
    return scan.open_ports;
}

fn u16LessThan(_: void, a: u16, b: u16) bool {
    return a < b;
}

/// One port's connect, as connects.run carries it.
const PortProbe = struct {
    target: connects.Target,
    /// A first try with a learned wait: if unanswered, the port gets a
    /// second try in the retry pass instead of counting as not open.
    deferrable: bool,
    /// A first try sent before the host had answered anything, so with
    /// no learned wait to use (see PortScan.firstTry).
    blind: bool = false,
};

/// A port whose first try went unanswered, waiting for its second.
const Deferred = struct {
    port: u16,
    /// How long the try before waited: at most half of PORT_TIMEOUT_MS,
    /// unless the try was blind.
    waited_ms: u32,
    /// The first try went out blind and waited the full
    /// PORT_TIMEOUT_MS, so the second gets a learned wait of its own.
    blind: bool = false,
};

/// One port scan's state: the source connects.run pulls ports from and
/// reports verdicts to, first for every port, then for the retries.
/// connects.run calls it one call at a time, so it needs no locks.
const PortScan = struct {
    run: Run,
    ip: [4]u8,
    pass: enum { first, retry, third } = .first,
    /// The first pass tries the range's ranked ports first (see
    /// nextFirstPort): this is the next ports.by_rank entry it looks at.
    next_ranked: usize = 0,
    /// Then every other port: the next one it tries; past `end` once
    /// the first pass is done.
    next_port: u32,
    start: u32,
    end: u32,
    /// `--timeout`: the same wait for every probe, and no retry pass.
    fixed_ms: ?u16,
    /// Otherwise the wait is learned from this host's answers as the
    /// scan goes.
    estimator: rtt.RttEstimator,
    /// The quickest answer so far, in microseconds: how far away the
    /// host is. Load only ever slows answers down, so a busy LAN host
    /// keeps a small one, while a distant host never gets below its
    /// distance (see firstTry).
    fastest_answer_us: u64 = std.math.maxInt(u64),
    /// Tries without an answer before the host's first one.
    unanswered: usize = 0,
    /// Said that the host is off the network, and not taken back.
    silence_explained: bool = false,
    open_ports: std.ArrayList(u16) = .empty,
    /// Ports a learned wait left unanswered, for their second try.
    /// The second pass then moves the ones still unanswered to the
    /// front, `silent_twice` of them, for a third try if it comes to
    /// that. (Each slot is handed out before any port can settle into
    /// it, so the list is never read where it was just written.)
    retries: std.ArrayList(Deferred) = .empty,
    next_retry: usize = 0,
    silent_twice: usize = 0,
    /// Second tries that got an answer: the first one was lost.
    answered_twice: usize = 0,
    next_third: usize = 0,
    /// Progress in half ports: a port settled by its first try counts
    /// two halves, a deferred one a half per try. So the `ports` phase
    /// keeps one unit per port, and still climbs through the first
    /// pass of a host whose ports nearly all wait for a second try.
    half_units: usize = 0,

    /// The next port to try, or null when this pass is done or the
    /// scan was asked to stop.
    pub fn next(self: *PortScan) ?PortProbe {
        if (self.run.stopRequested()) return null;
        switch (self.pass) {
            .first => return self.firstTry(self.nextFirstPort() orelse return null),
            .retry => {
                if (self.next_retry >= self.retries.items.len) return null;
                const deferred = self.retries.items[self.next_retry];
                self.next_retry += 1;
                // The wait learned by now, but never more than the
                // first try left of PORT_TIMEOUT_MS: if the link slowed
                // down meanwhile, the two tries together still wait no
                // longer than one fixed timeout would have. A blind
                // first try left nothing, yet still earned a second
                // (see firstTry).
                const left_ms = if (deferred.blind) PORT_TIMEOUT_MS else PORT_TIMEOUT_MS - deferred.waited_ms;
                const timeout_ms = @min(self.estimator.timeoutMs(), left_ms);
                return self.probe(deferred.port, timeout_ms, false);
            },
            .third => {
                if (self.next_third >= self.silent_twice) return null;
                const deferred = self.retries.items[self.next_third];
                self.next_third += 1;
                // The one wait past PORT_TIMEOUT_MS a port can get, and
                // only on a host that was losing probes.
                return self.probe(deferred.port, self.estimator.timeoutMs(), false);
            },
        }
    }

    /// The first pass's next port: the range's ranked ports, most often
    /// open first (ports.by_rank), then all the rest in ascending order.
    /// Null once the range is done.
    ///
    /// A scan opens with a burst of a few hundred SYNs, and some hosts
    /// rate-limit SYNs: they answer the first few of a burst and drop
    /// the rest. A home router answered its open DNS port 53 after up
    /// to 15 SYNs to closed ports, but not after 20 or more, nor to its
    /// own retransmits, until it had been left alone for a while: 100
    /// ms after 52 SYNs, 0.5 s after a 1-1024 scan. Its web ports
    /// answered regardless, and its closed ports were silent either
    /// way, so nothing a scan sees tells the lost open port from them;
    /// staying under that limit would take some 10 probes a second,
    /// against the 2000 a second ns makes. So the first probes, the
    /// ones such a host still answers, go to the ports most likely to
    /// be open, as nmap's do. Likely means how many Internet hosts
    /// Censys finds with the port open (scripts/port_counts.json), not
    /// a hand-picked list: picking the ports that mattered on one
    /// router would only fit that router. In port order the router's 53
    /// went out 53rd and no run found it; ranked, it goes out 5th to
    /// 18th, depending on the range, and is found. The order costs
    /// nothing: the same ports are tried, as fast.
    fn nextFirstPort(self: *PortScan) ?u16 {
        while (self.next_ranked < ports.by_rank.len) {
            const port = ports.by_rank[self.next_ranked];
            self.next_ranked += 1;
            if (port >= self.start and port <= self.end) return port;
        }
        while (self.next_port <= self.end) {
            const port: u16 = @intCast(self.next_port);
            self.next_port += 1;
            if (ports.rank(port) == 0) return port;
        }
        return null;
    }

    /// Least second tries answered before a scan counts its first pass
    /// as lossy (see needsThirdPass). The lossy hosts measured answered
    /// 4k-26k; scanme.nmap.org, 170 ms away, answers a few hundred as
    /// slow refusals that missed a tight wait (#71), which a third
    /// pass would only add a wait for. So it takes a scan big enough
    /// to overload a host in the first place.
    const LOSSY_MIN_ANSWERS = 1000;

    /// Whether the ports silent on both tries get a third, slower one.
    /// They do when many second tries got the answer the first did
    /// not: then the host was losing probes, not dropping closed ports.
    /// An iPhone on Wi-Fi, scanned at full pace, answered most of its
    /// 15-60k second tries, yet in 3 of 16 runs an open port still
    /// missed both: the phone answered nothing at all for seconds, or
    /// was busy enough to drop the port's SYN twice. A mesh router lost
    /// two of its ports in every such run. The third pass goes at the
    /// old thread pool's pace (connects.Pace.pool), which neither lost
    /// more ports to than before. A host that drops closed ports
    /// answers next to none of its retries, and one with a dropped port
    /// or two (a firewall on the path) has too few: neither pays for a
    /// third pass.
    fn needsThirdPass(self: *const PortScan) bool {
        if (self.run.stopRequested() or self.silent_twice == 0) return false;
        return self.answered_twice >= LOSSY_MIN_ANSWERS and
            10 * self.answered_twice >= self.retries.items.len;
    }

    /// A port's first try. A learned wait is used only when two tries
    /// of it fit in PORT_TIMEOUT_MS, and an unanswered first try earns
    /// a second, so one lost SYN cannot hide an open port. (The OS
    /// retransmits a SYN only after a second or more, well past either
    /// wait, so the single full wait never had a second try.) The
    /// second try waits for the end of the scan: right away, a host
    /// that stalls for a moment would miss both. Otherwise, on a slow
    /// link, the probe waits the full PORT_TIMEOUT_MS once, as a fixed
    /// timeout did. Either way no port costs more than it used to.
    ///
    /// A host that never answers faster than PORT_TIMEOUT_FLOOR_MS is
    /// far away, and there a port that misses the learned wait was
    /// nearly always slow to refuse, not lost: on scanme.nmap.org
    /// (~170 ms away) 67-430 of 1024 ports missed it every run, nearly
    /// all answered their second try, and that second pass cost more
    /// than the shorter waits saved (#71). So a far host gets the full
    /// wait too.
    ///
    /// The probes sent before the host's first answer have no learned
    /// wait yet, so they wait the full PORT_TIMEOUT_MS too. They are
    /// the scan's opening burst, a few hundred (connects.POOL_PACE),
    /// and with the ports most often open going first (nextFirstPort)
    /// they are also the ones most likely to be open: a single lost
    /// SYN there lost port 22 in every run that dropped it. So once
    /// the host has turned out near, a blind try left unanswered gets
    /// a second one after all (see done). It costs one learned wait,
    /// and only when such a port was silent; a far host, where silence
    /// nearly always meant a slow refusal, still gets none.
    ///
    /// Since such a try gets a second one anyway, it need not wait out
    /// PORT_TIMEOUT_MS either: once the host has turned out near, it
    /// waits the learned wait, and then until the opening burst has
    /// had no answer for that long (see waitCap and connects.Cut).
    /// On a host that drops closed ports, the opening burst used to
    /// hold its slots for the full wait and set the end of a short
    /// scan: a router's 1-1024 took 0.9s, and a scan whose first SYN
    /// to port 22 was lost took 0.5s however few ports it covered.
    fn firstTry(self: *PortScan, port: u16) PortProbe {
        if (self.fixed_ms) |ms| return self.probe(port, ms, false);
        if (!self.hasAnswered()) {
            var blind = self.probe(port, PORT_TIMEOUT_MS, false);
            blind.blind = true;
            blind.target.cut_floor_ms = PORT_TIMEOUT_FLOOR_MS;
            return blind;
        }
        if (self.learnedWait()) |learned_ms| return self.probe(port, learned_ms, true);
        return self.probe(port, PORT_TIMEOUT_MS, false);
    }

    /// How long a blind first try needs to wait (connects.run cuts it
    /// short to this): the learned wait, once the host has turned out
    /// near (see firstTry).
    pub fn waitCap(self: *const PortScan) ?u32 {
        return self.learnedWait();
    }

    /// The learned wait, when the host is near and two tries of it fit
    /// in PORT_TIMEOUT_MS (see firstTry); null when a port gets the
    /// full wait once instead.
    fn learnedWait(self: *const PortScan) ?u32 {
        const learned_ms = self.estimator.timeoutMs();
        const far = self.fastest_answer_us > PORT_TIMEOUT_FLOOR_MS * std.time.us_per_ms;
        if (far or 2 * learned_ms > PORT_TIMEOUT_MS) return null;
        return learned_ms;
    }

    fn probe(self: *PortScan, port: u16, timeout_ms: u32, deferrable: bool) PortProbe {
        return .{
            .target = .{ .ip = self.ip, .port = port, .timeout_ms = timeout_ms },
            .deferrable = deferrable,
        };
    }

    /// One port's verdict. An answer, open or refused, teaches its
    /// round trip to the probes that follow. Only open ports are
    /// recorded; closed (refused) and filtered (timeout) both mean "not
    /// open" and stay silent, which also keeps large filtered ranges
    /// from drowning in per-port stderr lines. Every probed port counts
    /// toward progress, open or not, and only after its `port` event,
    /// so a frontend never sees 100% before the last hit.
    pub fn done(self: *PortScan, p: PortProbe, outcome: connects.Outcome, elapsed_us: u64) void {
        if (outcome != .filtered) {
            if (self.silence_explained) self.withdrawExplanation();
            self.estimator.observe(elapsed_us);
            self.fastest_answer_us = @min(self.fastest_answer_us, elapsed_us);
        } else if (!self.hasAnswered()) {
            self.unanswered += 1;
            if (self.unanswered == SILENCE) self.explainSilence();
        }
        const port = p.target.port;
        if (self.pass == .retry) {
            if (outcome == .filtered) {
                self.retries.items[self.silent_twice] = .{ .port = port, .waited_ms = p.target.timeout_ms };
                self.silent_twice += 1;
            } else {
                self.answered_twice += 1;
            }
        }
        // Progress was full after the second pass already.
        if (self.pass == .third) {
            if (outcome == .open) self.recordOpen(port);
            return;
        }
        switch (outcome) {
            .open => self.recordOpen(port),
            .refused => {},
            // A blind try ends a full wait after it went out, by when a
            // near host has long since answered something, or sooner,
            // cut short because the host had (see waitCap).
            .filtered => if (p.deferrable or (p.blind and (self.learnedWait() != null or cutShort(p, elapsed_us)))) {
                self.retries.appendAssumeCapacity(.{ .port = port, .waited_ms = p.target.timeout_ms, .blind = p.blind });
                self.advanceHalves(1);
                return;
            },
        }
        self.advanceHalves(if (self.pass == .first) 2 else 1);
    }

    /// Whether any port was open or refused so far.
    fn hasAnswered(self: *const PortScan) bool {
        return self.fastest_answer_us != std.math.maxInt(u64);
    }

    /// The unanswered tries after which a scan says why, if it knows (see
    /// explainSilence). They are the ports most often open, which go out
    /// first, so this comes about half a second into a scan.
    const SILENCE = 100;

    /// Say that the host is not on a network of this computer, if so and
    /// it has answered nothing. Whoever waits can stop the scan then. It
    /// does not stop by itself: the host may still be reachable, with one
    /// open port among thousands that stay silent.
    fn explainSilence(self: *PortScan) void {
        const run = self.run;
        // Nobody reads along without either.
        if (!run.stream and run.display == null) return;
        if (self.hasAnswered() or !reach.isOffNetwork(self.ip)) return;
        self.silence_explained = true;
        if (run.json) return events.Event.print(.{ .off_network = .{ .ip = self.ip } }, run.io, run.stdout_mutex);
        var buf: [15]u8 = undefined;
        // On stderr, so that the results stay the only thing on stdout.
        std.debug.print("{s} has not answered so far, and this computer is not on its network. It may be out of reach.\n", .{utils.formatIp(&buf, self.ip)});
    }

    /// The host answered after all, if only to refuse a port.
    fn withdrawExplanation(self: *PortScan) void {
        self.silence_explained = false;
        const run = self.run;
        if (run.json) return events.Event.print(.{ .answered = .{ .ip = self.ip } }, run.io, run.stdout_mutex);
        var buf: [15]u8 = undefined;
        std.debug.print("{s} has answered now.\n", .{utils.formatIp(&buf, self.ip)});
    }

    /// Whether a probe ended before its own wait did: connects.run cut
    /// it short.
    fn cutShort(p: PortProbe, elapsed_us: u64) bool {
        return elapsed_us < @as(u64, p.target.timeout_ms) * std.time.us_per_ms;
    }

    fn recordOpen(self: *PortScan, port: u16) void {
        const run = self.run;
        if (run.stream) printOpenPort(run.io, run.stdout_mutex, port, run.json);
        run.addFound();
        self.open_ports.append(run.allocator, port) catch |err| {
            std.debug.print("Error appending port {}: {}\n", .{ port, err });
        };
    }

    /// Count `halves` more half ports, advancing progress by every
    /// whole port they complete.
    fn advanceHalves(self: *PortScan, halves: usize) void {
        const before = self.half_units;
        self.half_units += halves;
        for (before / 2..self.half_units / 2) |_| self.run.advance();
    }
};

/// One streamed port-scan hit, in text or JSON form, named from the
/// embedded port table.
fn printOpenPort(io: std.Io, stdout_mutex: *std.Io.Mutex, port: u16, json: bool) void {
    const service = ports.lookup(port);
    if (json) {
        events.Event.print(.{ .port = .{ .port = port, .service = service } }, io, stdout_mutex);
    } else if (service) |s| {
        utils.printStdout(io, stdout_mutex, "Open port: {d} ({s})\n", .{ port, s.name });
    } else {
        utils.printStdout(io, stdout_mutex, "Open port: {d}\n", .{port});
    }
}

// ---------------------------------------------------------------------------
// Host discovery: one TCP connect per IP, many in flight at once
// (sweepHosts), or with --ping one ping per IP from inside the process
// (pingSweep).
// ---------------------------------------------------------------------------

pub const NetworkScanOptions = struct {
    /// `--ping`: one ping per IP instead of the TCP sweep, multicast
    /// listener and neighbor-table harvest.
    ping: bool = false,
    resolve_hostname: bool = false,
    resolve_vendor: bool = false,
    oui_file: ?[]const u8 = null,
    /// Ask this parent process for the neighbor table instead of
    /// reading it (`--neighbor-table=parent`, see neighbor_table.zig).
    /// Needs `run.json`: the request goes out as an event on stdout.
    neighbor_parent: ?*neighbor_table.Parent = null,
    /// Streamed results are "Host ... is online" lines, or `host`
    /// events with --json; the display shows from just after the
    /// header to just before the results.
    run: RunOptions = .{},
};

/// Everything a subnet scan has found so far. It lives on
/// scanNetwork's stack, and each part has its own lock, since the
/// sweep, the multicast listener and the harvest add to it at once.
const Findings = struct {
    hosts: std.ArrayList([4]u8) = .empty,
    hosts_mutex: std.Io.Mutex = .init,
    macs: std.AutoHashMapUnmanaged([4]u8, [6]u8) = .empty,
    macs_mutex: std.Io.Mutex = .init,
    /// Names multicast replies gave away, for `--hostname`.
    names: NameCache = .{},
    /// What multicast replies say each host is. No lock:
    /// only the listener's thread writes it, and it is read once that
    /// thread has ended.
    announced: std.AutoHashMapUnmanaged([4]u8, kind.Announced) = .empty,

    fn deinit(self: *Findings, allocator: std.mem.Allocator) void {
        self.hosts.deinit(allocator);
        self.macs.deinit(allocator);
        self.names.deinit(allocator);
        self.announced.deinit(allocator);
    }
};

/// What every worker of a subnet scan is handed: the run, and where
/// its findings go. Plain values and a pointer, so passing it to
/// threads by value is safe. All threads are joined before the scan
/// returns.
const Discovery = struct {
    run: Run,
    findings: *Findings,

    /// Record a host as found and count it, then print it, tagged with
    /// how it was found, when results stream. Sources race (the TCP
    /// sweep and the multicast listener run side by side), so the first
    /// report of a host wins and later ones are dropped.
    fn reportHost(self: Discovery, ip: [4]u8, comptime source: HostSource) void {
        const run = self.run;
        self.findings.hosts_mutex.lockUncancelable(run.io);
        defer self.findings.hosts_mutex.unlock(run.io);
        if (containsIp(self.findings.hosts.items, ip)) return;
        self.findings.hosts.append(run.allocator, ip) catch return;
        run.addFound();
        if (run.stream) printHost(run.io, run.stdout_mutex, ip, source, run.json);
    }

    /// The host found at `index`, counting from the first, or null when
    /// fewer have been found.
    fn foundAt(self: Discovery, index: usize) ?[4]u8 {
        const io = self.run.io;
        self.findings.hosts_mutex.lockUncancelable(io);
        defer self.findings.hosts_mutex.unlock(io);
        const hosts = self.findings.hosts.items;
        return if (index < hosts.len) hosts[index] else null;
    }

    fn isFound(self: Discovery, ip: [4]u8) bool {
        self.findings.hosts_mutex.lockUncancelable(self.run.io);
        defer self.findings.hosts_mutex.unlock(self.run.io);
        return containsIp(self.findings.hosts.items, ip);
    }

    fn recordMac(self: Discovery, ip: [4]u8, mac: [6]u8) void {
        self.findings.macs_mutex.lockUncancelable(self.run.io);
        defer self.findings.macs_mutex.unlock(self.run.io);
        self.findings.macs.put(self.run.allocator, ip, mac) catch return;
    }
};

const HostSource = events.HostSource;
const HostDetail = events.HostDetail;

/// One streamed discovery hit, e.g. `Host 192.168.1.10 is online (arp)`
/// or `{"type":"host","ip":"192.168.1.10","source":"arp"}`. Text tags
/// the hosts the sweep's own probe did not find; JSON always names the
/// source.
fn printHost(io: std.Io, stdout_mutex: *std.Io.Mutex, ip: [4]u8, comptime source: HostSource, json: bool) void {
    if (json) {
        events.Event.print(.{ .host = .{ .ip = ip, .source = source } }, io, stdout_mutex);
    } else {
        var ip_buf: [15]u8 = undefined;
        const ip_text = utils.formatIp(&ip_buf, ip);
        const suffix = switch (source) {
            .tcp, .ping => "",
            .arp, .mdns, .ssdp => " (" ++ @tagName(source) ++ ")",
        };
        utils.printStdout(io, stdout_mutex, "Host {s} is online" ++ suffix ++ "\n", .{ip_text});
    }
}

/// Probe one TCP port on every IP in the list, many at a time
/// (connects.run), and return once each has answered or timed
/// out. A connect that succeeds or is actively refused proves a host is
/// up; only silence means "no answer". Every probed IP counts toward
/// the current phase, answered or not. A stop request keeps new IPs
/// from being probed.
fn sweepHosts(shares: Discovery, ips: []const [4]u8) void {
    const HostProbe = struct { target: connects.Target };
    const Sweep = struct {
        discovery: Discovery,
        ips: []const [4]u8,
        index: usize = 0,

        pub fn next(self: *@This()) ?HostProbe {
            if (self.index >= self.ips.len or self.discovery.run.stopRequested()) return null;
            const ip = self.ips[self.index];
            self.index += 1;
            return .{ .target = .{ .ip = ip, .port = TCP_PROBE_PORT, .timeout_ms = CONNECT_TIMEOUT_MS } };
        }

        pub fn done(self: *@This(), probe: HostProbe, outcome: connects.Outcome, _: u64) void {
            if (outcome != .filtered) self.discovery.reportHost(probe.target.ip, .tcp);
            self.discovery.run.advance();
        }
    };
    var sweep: Sweep = .{ .discovery = shares, .ips = ips };
    connects.run(HostProbe, shares.run.allocator, shares.run.io, &sweep, .fixed) catch |err| switch (err) {
        // Partway through: the hosts not yet probed are missing, and
        // the other probes' answers still count.
        error.OutOfSockets => std.debug.print("tcp sweep stopped: out of sockets; hosts it did not reach may be missing\n", .{}),
        else => std.debug.print("tcp sweep skipped: {}\n", .{err}),
    };
}

/// The end of a subnet scan, once discovery is done: details (MAC,
/// manufacturer, name) when asked for, then the results. The display
/// comes down only now, so it shows the name lookups too, and the
/// elapsed time covers everything up to the results.
fn reportResults(d: Discovery, options: NetworkScanOptions, started: std.Io.Timestamp) void {
    const run = d.run;
    const hosts = d.findings.hosts.items;
    std.mem.sort([4]u8, hosts, {}, ipLessThan);

    // Lives through printing: vendor names from --oui-file point into it.
    var oui_db = oui.OuiDatabase.init(run.allocator);
    defer oui_db.deinit();
    // Without memory for the details, the plain list still names every host.
    const details: ?[]HostDetail = if (options.resolve_hostname or options.resolve_vendor)
        collectDetails(d, options, &oui_db) catch null
    else
        null;
    defer if (details) |list| {
        for (list) |detail| {
            if (detail.hostname) |h| run.allocator.free(h);
        }
        run.allocator.free(list);
    };
    const elapsed_ns = started.durationTo(std.Io.Clock.now(.awake, run.io)).nanoseconds;
    run.endDisplay();
    printResults(run, hosts, details, options, elapsed_ns);
}

/// The closing recap, under one lock so nothing interleaves. Text lists
/// every host, sorted, as a table when `details` were asked for, then
/// a count and the elapsed time; when results streamed this is their
/// diffable record, otherwise the only one. JSON consumers have every
/// host from the streamed events already, so JSON adds a `host_detail`
/// event per host only when details were asked for, and always ends
/// with `{"type":"summary","hosts":N,"elapsed_ms":M}`.
fn printResults(run: Run, hosts: []const [4]u8, details: ?[]const HostDetail, options: NetworkScanOptions, elapsed_ns: i96) void {
    run.stdout_mutex.lockUncancelable(run.io);
    defer run.stdout_mutex.unlock(run.io);
    var buf: [2048]u8 = undefined;
    var writer = utils.stdoutWriter(run.io, &buf);
    const out = &writer.interface;
    printResultsTo(out, run, hosts, details, options, elapsed_ns) catch {};
    out.flush() catch {};
}

fn printResultsTo(out: *std.Io.Writer, run: Run, hosts: []const [4]u8, details: ?[]const HostDetail, options: NetworkScanOptions, elapsed_ns: i96) !void {
    if (run.json) {
        if (details) |list| {
            for (list) |detail| try events.Event.write(.{ .host_detail = .{
                .detail = detail,
                .hostname = options.resolve_hostname,
                .vendor = options.resolve_vendor,
            } }, out);
        }
        const elapsed_ms: i64 = @intCast(@divTrunc(elapsed_ns, std.time.ns_per_ms));
        return events.Event.write(.{ .summary = .{ .found = .{ .hosts = hosts.len }, .elapsed_ms = elapsed_ms } }, out);
    }
    if (details) |list| {
        if (list.len > 0) try printDetailRow(out, options, "IP", "HOSTNAME", "MAC", "MANUFACTURER");
        for (list) |d| {
            var ip_buf: [15]u8 = undefined;
            var mac_buf: [17]u8 = undefined;
            const mac = if (d.mac) |m| utils.formatMac(&mac_buf, m) else "-";
            try printDetailRow(out, options, utils.formatIp(&ip_buf, d.ip), d.hostname orelse "-", mac, d.vendor orelse "-");
        }
    } else {
        for (hosts) |ip| {
            var ip_buf: [15]u8 = undefined;
            try out.print("{s}\n", .{utils.formatIp(&ip_buf, ip)});
        }
    }
    const seconds = @as(f64, @floatFromInt(elapsed_ns)) / std.time.ns_per_s;
    const noun: []const u8 = if (hosts.len == 1) "host" else "hosts";
    try out.print("{d} {s} up ({d:.1}s{s})\n", .{ hosts.len, noun, seconds, interruptedNote(run.stopRequested()) });
}

/// One row of the details table: the IP, then HOSTNAME when names were
/// asked for, and MAC and MANUFACTURER when vendors were. The last
/// column is not padded.
fn printDetailRow(out: *std.Io.Writer, options: NetworkScanOptions, ip: []const u8, hostname: []const u8, mac: []const u8, vendor: []const u8) !void {
    try out.print("{s: <17}", .{ip});
    if (!options.resolve_vendor) return out.print("{s}\n", .{hostname});
    if (options.resolve_hostname) try out.print("{s: <26}", .{hostname});
    try out.print("{s: <19}{s}\n", .{ mac, vendor });
}

/// One HostDetail per found host (already sorted), with the MAC from
/// the ARP table, the manufacturer from the OUI database, and the
/// hostname, as asked for. Name lookups are the slow part (seconds
/// after the sweep), so they run in parallel as the `identify` phase.
/// Caller frees the hostnames and the slice.
fn collectDetails(d: Discovery, options: NetworkScanOptions, oui_db: *oui.OuiDatabase) ![]HostDetail {
    const run = d.run;
    const found = d.findings.hosts.items;
    const details = try run.allocator.alloc(HostDetail, found.len);
    for (details, found) |*detail, ip| {
        var mac = d.findings.macs.get(ip);
        // On Windows, SendARP finds the MACs the table lacks (the
        // machine's own, say) when vendors are asked for.
        if (mac == null and options.resolve_vendor) mac = c_bindings.getMacSendArp(ip);
        detail.* = .{ .ip = ip, .mac = mac };
    }

    if (options.resolve_vendor) {
        if (options.oui_file) |fpath| {
            oui_db.loadFile(run.io, fpath) catch |err| {
                std.debug.print("warning: failed to load oui file '{s}': {}\n", .{ fpath, err });
            };
        }
        for (details) |*detail| {
            if (detail.mac) |mac| detail.vendor = oui_db.lookup(mac);
        }
    }

    if (options.resolve_hostname) resolveHostnames(run, details, &d.findings.names);
    for (details) |*detail| {
        detail.kind = kind.of(d.findings.announced.get(detail.ip) orelse .{}, detail.hostname, detail.vendor);
    }
    // Only `--resolve`, which asks for both, reports the kind.
    if (options.resolve_hostname and options.resolve_vendor) {
        var buf: [default_route.max_routers][4]u8 = undefined;
        markRouters(details, default_route.routers(&buf));
    }
    return details;
}

/// Say that the hosts at the addresses in `routers` are routers,
/// whatever else they look like: a router with a disk is still the
/// router. An address no host was found at is passed over, since a route
/// to it proves nothing.
pub fn markRouters(details: []HostDetail, routers: []const [4]u8) void {
    for (details) |*detail| {
        if (containsIp(routers, detail.ip)) detail.kind = .router;
    }
}

/// Look up every host's name, 16 at a time, as the `identify` phase. A
/// host whose mDNS name a multicast reply already gave skips the mDNS
/// query. A stop request keeps the pool from starting new lookups.
fn resolveHostnames(run: Run, details: []HostDetail, names: *NameCache) void {
    run.startPhase(.identify, details.len);
    const Lookup = struct {
        run: Run,
        details: []HostDetail,
        names: *NameCache,

        fn each(self: @This(), index: usize) void {
            const ip = self.details[index].ip;
            var name_buf: [256]u8 = undefined;
            const heard = self.names.get(self.run, ip, &name_buf);
            self.details[index].hostname = resolver.resolveHostName(self.run.allocator, ip, heard);
            self.run.advance();
        }
    };
    forEachParallel(run, 16, details.len, Lookup{ .run = run, .details = details, .names = names });
}

fn ipLessThan(_: void, a: [4]u8, b: [4]u8) bool {
    return utils.ipToU32(a) < utils.ipToU32(b);
}

/// Print the one-line header every network scan starts with.
fn printScanHeader(run: Run, cidr: []const u8, range: utils.IpRange) void {
    if (run.json) {
        events.Event.print(.{ .start = .{ .cidr = cidr, .first = range.start, .last = range.end } }, run.io, run.stdout_mutex);
    } else {
        var first_buf: [15]u8 = undefined;
        var last_buf: [15]u8 = undefined;
        utils.printStdout(run.io, run.stdout_mutex, "Scanning network: {s} (Range: {s} - {s})\n", .{
            cidr, utils.formatIp(&first_buf, range.start), utils.formatIp(&last_buf, range.end),
        });
    }
}

/// How long a ping waits for its reply, in milliseconds: what ping(1)
/// is told to wait (see pingArgv), so both paths find the same hosts.
const PING_TIMEOUT_MS = 1000;

/// How many echoes the in-process sweep keeps unanswered at once. Each
/// one to a host on the local link also holds a neighbour (ARP) entry
/// while it waits, and Linux caps that table at 1024 entries by default
/// (gc_thresh3), so this stays well under that.
const MAX_PINGS_IN_FLIGHT = 512;

/// How many ping(1) processes run at once, when ping(1) does the work.
/// A /24 still pings every host at once; larger ranges go in waves of
/// this many, instead of starting a process per host all together (a
/// /16 would be 65,534, far past the per-user process limit).
const MAX_PING_PROCESSES = 256;

/// Ping every IP in the list. `observer.pinged(index, answered)` runs
/// as each host's fate is known; a host never pinged (after a stop
/// request) is never reported.
///
/// The echoes go out from inside ns (icmp_ping.c), with no privileges,
/// paced, with up to MAX_PINGS_IN_FLIGHT waiting at once: no process
/// per host, and each host waits its own PING_TIMEOUT_MS instead of
/// for the slowest host of its wave. Where Linux forbids that (the
/// user's group outside net.ipv4.ping_group_range), ping(1) does it
/// instead, in waves (pingWave). Windows and macOS always allow it:
/// there it fails only when the system is out of handles or
/// descriptors, which would stop ping(1) too, so that is
/// error.PingUnavailable.
///
/// After a stop request no new pings start; those already out are
/// waited for, about 1s at most, so the hosts that answered are kept.
/// If a ping(1) cannot even start (out of processes, say), the sweep
/// stops, waits for the pings already running, and returns that error.
fn pingSweep(run: Run, ips: []const [4]u8, observer: anytype) !void {
    if (try icmpSweep(run, ips, observer) == .done) return;
    if (comptime builtin.os.tag != .linux) return error.PingUnavailable;

    var first: usize = 0;
    while (first < ips.len and !run.stopRequested()) {
        const last = @min(first + MAX_PING_PROCESSES, ips.len);
        try pingWave(run, ips, first, last, observer);
        first = last;
    }
}

/// pingSweep from inside the process, reporting through `observer`.
/// `.unavailable` when this system does not allow it; then nothing was
/// pinged or reported.
fn icmpSweep(run: Run, ips: []const [4]u8, observer: anytype) !c_bindings.IcmpSweep {
    const Context = struct {
        run: Run,
        observer: @TypeOf(observer),

        fn pinged(ctx: ?*anyopaque, index: usize, answered: c_int) callconv(.c) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            self.observer.pinged(index, answered != 0);
        }

        fn stopRequested(ctx: ?*anyopaque) callconv(.c) c_int {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            return @intFromBool(self.run.stopRequested());
        }
    };
    var context: Context = .{ .run = run, .observer = observer };
    const c_observer: c_bindings.IcmpObserver = .{
        .ctx = &context,
        .pinged = Context.pinged,
        .stop_requested = Context.stopRequested,
    };
    return c_bindings.icmpPingSweep(ips, PING_TIMEOUT_MS, MAX_PINGS_IN_FLIGHT, &c_observer);
}

/// One wave of the ping(1) fallback (Linux): ips[first..last], at most
/// MAX_PING_PROCESSES. Each wave is spawned from this thread, one
/// process after another (std's spawn allocates, which only slows down
/// when hundreds of threads do it at once), then every ping gets a
/// thread of its own to wait on it, so results arrive in completion
/// order. Running pings are waited for, never killed: killing would
/// discard the exit status of pings that had already answered. A
/// terminal Ctrl+C reaches them too (they share ns's process group or
/// console), and each gives up after about 1s anyway.
fn pingWave(
    run: Run,
    ips: []const [4]u8,
    first: usize,
    last: usize,
    observer: anytype,
) !void {
    const Waiter = struct {
        run: Run,
        child: std.process.Child,
        index: usize,
        observer: @TypeOf(observer),

        fn wait(w: *@This()) void {
            const term = w.child.wait(w.run.io) catch null;
            const answered = if (term) |t| switch (t) {
                .exited => |code| code == 0,
                else => false,
            } else false;
            w.observer.pinged(w.index, answered);
        }
    };
    var waiters: [MAX_PING_PROCESSES]Waiter = undefined;
    var threads: [MAX_PING_PROCESSES]?Thread = undefined;
    var spawned: usize = 0;
    var spawn_error: ?anyerror = null;

    for (ips[first..last], first..) |ip, index| {
        if (run.stopRequested()) break;
        var ip_buf: [15]u8 = undefined;
        const ip_text = utils.formatIp(&ip_buf, ip);
        var argv_buf: [7][]const u8 = undefined;
        const child = std.process.spawn(run.io, .{
            .argv = pingArgv(&argv_buf, ip_text),
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
        }) catch |err| {
            spawn_error = err;
            break;
        };
        waiters[spawned] = .{ .run = run, .child = child, .index = index, .observer = observer };
        spawned += 1;
    }

    // A thread per ping, so each is heard the moment it ends. If a
    // thread cannot start, its ping is waited for after the others.
    for (waiters[0..spawned], threads[0..spawned]) |*waiter, *thread| {
        thread.* = Thread.spawn(.{}, Waiter.wait, .{waiter}) catch null;
    }
    for (waiters[0..spawned], threads[0..spawned]) |*waiter, thread| {
        if (thread) |t| t.join() else waiter.wait();
    }
    if (spawn_error) |err| return err;
}

/// One ping(1) command line that waits about 1s for a single reply,
/// built in `buf`: -W counts seconds on Linux, the only OS that ever
/// needs ping(1) (see pingSweep).
fn pingArgv(buf: *[7][]const u8, ip: []const u8) []const []const u8 {
    buf.* = .{ "ping", "-c", "1", "-W", "1", "-q", ip };
    return buf;
}

// ---------------------------------------------------------------------------
// Subnet scans: the TCP-connect sweep plus multicast and the ARP
// harvest, which is what `ns -s` runs by default, or one ping per IP.
// ---------------------------------------------------------------------------

const TCP_PROBE_PORT = 80;

/// Find live hosts in a subnet, without root, and print them: the
/// header, then (as results stream) each host, then the recap
/// (reportResults).
///
/// By default, three steps: probe one common TCP port per IP (a
/// connect that succeeds or is actively refused proves the host is up;
/// only a timeout means "no answer"), then read the neighbor table for
/// quiet devices that ignore TCP. An entry the kernel confirmed just
/// now is reported as is; an older one gets a ping first -- ARP
/// entries linger after hosts leave, so an old entry alone is not
/// proof. On an attached subnet, a multicast listener runs alongside
/// both (see MulticastListener): its replies need no ping, being fresh
/// proof. With options.ping, every IP gets one ping instead: a fallback
/// for networks where TCP probing is filtered.
pub fn scanNetwork(
    allocator: std.mem.Allocator,
    io: std.Io,
    cidr: []const u8,
    options: NetworkScanOptions,
) !void {
    const network = try utils.parseCidr(cidr);
    const ip_range = try utils.getIpRange(network);

    var stdout_mutex: std.Io.Mutex = .init;
    var own_tracker: progress.Tracker = .{};
    const run: Run = .init(allocator, io, &stdout_mutex, &own_tracker, options.run, options.neighbor_parent);
    printScanHeader(run, cidr, ip_range);
    // After the header: nothing else reaches stdout until the results.
    run.beginDisplay();
    // Down on every return path; reportResults takes it down first.
    defer run.endDisplay();
    const started = std.Io.Clock.now(.awake, io);

    const hosts = utils.usableHosts(network, ip_range);
    var targets = try utils.collectIps(allocator, hosts.start, hosts.end);
    defer targets.deinit(allocator);
    var findings: Findings = .{};
    defer findings.deinit(allocator);
    const discovery: Discovery = .{ .run = run, .findings = &findings };

    if (options.ping) {
        try pingHosts(discovery, targets.items);
    } else {
        sweepAndHarvest(discovery, targets.items, hosts, options);
    }
    reportResults(discovery, options, started);
}

/// The default discovery (see scanNetwork). The multicast listener
/// lasts until this returns: replies stop counting before the results
/// are sorted and printed, so nothing adds to them any more.
fn sweepAndHarvest(discovery: Discovery, targets: []const [4]u8, hosts: utils.IpRange, options: NetworkScanOptions) void {
    const run = discovery.run;
    var listener: MulticastListener = undefined;
    const listening = listener.start(discovery, hosts.start, hosts.end, options);
    defer if (listening) listener.finish();

    // Read quietly: harvestArp reads it again and says why it can't.
    const known_before = readNeighbors(run, .{ .quiet = true });
    defer if (known_before) |table| run.allocator.free(table);

    run.startPhase(.sweep, targets.len);
    sweepHosts(discovery, targets);
    harvestArp(discovery, hosts.start, hosts.end, known_before);
}

/// `--ping` discovery: every IP gets one ping, and each host that
/// answers is reported the moment its ping ends. The neighbor table
/// then supplies MACs for --vendor; the pings confirmed every host
/// themselves.
fn pingHosts(discovery: Discovery, targets: []const [4]u8) !void {
    const run = discovery.run;
    const Sweep = struct {
        discovery: Discovery,
        ips: []const [4]u8,

        pub fn pinged(self: @This(), index: usize, answered: bool) void {
            if (answered) self.discovery.reportHost(self.ips[index], .ping);
            self.discovery.run.advance();
        }
    };
    run.startPhase(.sweep, targets.len);
    try pingSweep(run, targets, Sweep{ .discovery = discovery, .ips = targets });

    const table = readNeighbors(run, .{}) orelse return;
    defer run.allocator.free(table);
    for (table) |entry| {
        if (entry.mac) |mac| discovery.recordMac(entry.ip, mac);
    }
}

/// Names that multicast replies gave away, keyed by IP, so `--hostname`
/// can skip the per-host mDNS query for those hosts. Only mDNS names
/// are kept: an SSDP reply names the device's software, not the device.
const NameCache = struct {
    map: std.AutoHashMapUnmanaged([4]u8, []u8) = .empty,
    mutex: std.Io.Mutex = .init,

    /// Keep the first name heard for `ip`.
    fn put(self: *NameCache, run: Run, ip: [4]u8, name: []const u8) void {
        self.mutex.lockUncancelable(run.io);
        defer self.mutex.unlock(run.io);
        const entry = self.map.getOrPut(run.allocator, ip) catch return;
        if (entry.found_existing) return;
        entry.value_ptr.* = run.allocator.dupe(u8, name) catch {
            self.map.removeByPtr(entry.key_ptr);
            return;
        };
    }

    /// The name heard for `ip`, copied into `buf`, or null when none was.
    fn get(self: *NameCache, run: Run, ip: [4]u8, buf: *[256]u8) ?[]const u8 {
        self.mutex.lockUncancelable(run.io);
        defer self.mutex.unlock(run.io);
        const name = self.map.get(ip) orelse return null;
        const len = @min(name.len, buf.len);
        @memcpy(buf[0..len], name[0..len]);
        return buf[0..len];
    }

    fn deinit(self: *NameCache, allocator: std.mem.Allocator) void {
        var values = self.map.valueIterator();
        while (values.next()) |name| allocator.free(name.*);
        self.map.deinit(allocator);
    }
};

/// Multicast discovery, alongside the TCP sweep and the ARP harvest:
/// one mDNS service-enumeration query and one SSDP search go to their
/// groups, and a thread of its own reports every in-range host that
/// answers. Phones, printers, TVs and speakers often drop TCP and ICMP
/// yet answer these. Replies come back by unicast to our own ephemeral
/// port, so the system's mDNS or SSDP service is never in the way. The
/// listener only lasts as long as the phases it runs beside: a reply
/// that comes later is lost, but the scan never waits for one.
///
/// It also asks each host for its name the moment the host is found. A
/// phone asleep on Wi-Fi can take most of a second to answer, longer
/// than the per-host lookup waits. Behind a router, where multicast does
/// not reach, it asks each host directly for its services too.
const MulticastListener = struct {
    discovery: Discovery,
    socket: c_bindings.MulticastSocket,
    first: [4]u8,
    last: [4]u8,
    /// The range is on an attached subnet, so multicast reaches it.
    on_link: bool,
    /// Ask each host found for its name too (`--hostname`/`--resolve`).
    ask_names: bool,
    /// Ask for models too, which say what kind of device each host is
    /// (`--resolve`).
    ask_models: bool,
    stop: std.atomic.Value(bool),
    thread: ?Thread,

    /// How long to wait for a reply before checking whether to stop.
    const POLL_MS = 50;
    /// When the queries go out a second time, so one lost datagram
    /// cannot hide every device. Still well inside any sweep that has
    /// a silent IP (CONNECT_TIMEOUT_MS).
    const RESEND_MS = 250;

    /// Open the socket and start listening. False, with nothing to
    /// clean up, when there is nothing to ask (the range is behind a
    /// router and no names are wanted) or the socket or thread cannot be
    /// had.
    fn start(self: *MulticastListener, d: Discovery, first: [4]u8, last: [4]u8, options: NetworkScanOptions) bool {
        if (utils.ipToU32(first) > utils.ipToU32(last)) return false;
        const local = c_bindings.MulticastSocket.localAddress(first, last);
        if (local == null and !options.resolve_hostname) return false;
        const socket = c_bindings.MulticastSocket.open(local orelse .{ 0, 0, 0, 0 }) orelse return false;
        self.* = .{
            .discovery = d,
            .socket = socket,
            .first = first,
            .last = last,
            .on_link = local != null,
            .ask_names = options.resolve_hostname,
            .ask_models = options.resolve_hostname and options.resolve_vendor,
            .stop = .init(false),
            .thread = null,
        };
        self.sendQueries();
        self.thread = Thread.spawn(.{}, listen, .{self}) catch {
            socket.close();
            return false;
        };
        return true;
    }

    /// Stop listening and close the socket. Safe to call twice.
    fn finish(self: *MulticastListener) void {
        const thread = self.thread orelse return;
        self.stop.store(true, .monotonic);
        // Without this, stopping waits out the rest of the poll.
        self.socket.wake();
        thread.join();
        self.thread = null;
        self.socket.close();
    }

    fn sendQueries(self: *MulticastListener) void {
        if (!self.on_link) return;
        _ = self.socket.send(multicast.MDNS_GROUP, multicast.MDNS_PORT, multicast.services_query);
        _ = self.socket.send(multicast.SSDP_GROUP, multicast.SSDP_PORT, multicast.ssdp_search);
        if (!self.ask_models) return;
        for (multicast.model_queries) |query| {
            _ = self.socket.send(multicast.MDNS_GROUP, multicast.MDNS_PORT, query.packet);
        }
    }

    fn listen(self: *MulticastListener) void {
        const run = self.discovery.run;
        const started = std.Io.Clock.now(.awake, run.io);
        var resent = false;
        // How many of the hosts found so far have been asked.
        var asked: usize = 0;
        var buf: [9000]u8 = undefined;

        while (!self.stop.load(.monotonic) and !run.stopRequested()) {
            if (!resent) {
                const elapsed = started.durationTo(std.Io.Clock.now(.awake, run.io)).nanoseconds;
                if (elapsed >= RESEND_MS * std.time.ns_per_ms) {
                    self.sendQueries();
                    resent = true;
                }
            }
            if (self.ask_names) self.askFound(&asked);
            const datagram = (self.socket.recv(POLL_MS, &buf) catch return) orelse continue;
            if (!utils.ipInRange(datagram.from, self.first, self.last)) continue;
            switch (multicast.classify(datagram.data) orelse continue) {
                .mdns => {
                    self.discovery.reportHost(datagram.from, .mdns);
                    var casts = false;
                    if (self.announced(datagram.from)) |host| {
                        var services = multicast.ServiceTypes.init(datagram.data);
                        while (services.next()) |service| {
                            host.heardService(service);
                            if (!self.on_link and self.ask_models) self.askModel(datagram.from, service);
                        }
                        var attributes = multicast.Attributes.init(datagram.data, datagram.from);
                        while (attributes.next()) |attribute| {
                            if (std.ascii.startsWithIgnoreCase(attribute.service, "_googlecast.")) casts = true;
                            host.heardAttribute(attribute.service, attribute.key, attribute.value);
                        }
                    }
                    // A Google Cast device's own address record there is
                    // named after a random id, which is no name to show.
                    var name_buf: [256]u8 = undefined;
                    if (!casts) if (multicast.hostName(datagram.data, datagram.from, &name_buf)) |name| {
                        self.discovery.findings.names.put(run, datagram.from, name);
                    };
                },
                .ssdp => {
                    self.discovery.reportHost(datagram.from, .ssdp);
                    if (self.announced(datagram.from)) |host| host.heardSsdp(datagram.data);
                },
            }
        }
    }

    /// Where to note what `ip` says it is. Null when out of memory: its
    /// kind then rests on its name and manufacturer.
    fn announced(self: *MulticastListener, ip: [4]u8) ?*kind.Announced {
        const entry = self.discovery.findings.announced.getOrPut(self.discovery.run.allocator, ip) catch return null;
        if (!entry.found_existing) entry.value_ptr.* = .{};
        return entry.value_ptr;
    }

    /// Send every host found since the last call the unicast mDNS name
    /// query the per-host lookup would send later, so its answer is in
    /// the cache by then. `asked` counts the hosts already asked.
    fn askFound(self: *MulticastListener, asked: *usize) void {
        while (self.discovery.foundAt(asked.*)) |ip| : (asked.* += 1) {
            var query_buf: [64]u8 = undefined;
            _ = self.socket.send(ip, multicast.MDNS_PORT, multicast.reverseQuery(&query_buf, ip));
            if (!self.on_link and self.ask_models) _ = self.socket.send(ip, multicast.MDNS_PORT, multicast.services_query);
        }
    }

    /// Ask `ip` for its model if `service`, which it lists, gives one.
    fn askModel(self: *MulticastListener, ip: [4]u8, service: []const u8) void {
        for (multicast.model_queries) |query| {
            if (!std.ascii.eqlIgnoreCase(service, query.service)) continue;
            _ = self.socket.send(ip, multicast.MDNS_PORT, query.packet);
        }
    }
};

/// Read the neighbor table for in-range hosts the TCP sweep missed. The
/// sweep's own connects make the kernel ARP every on-link address, so a
/// quiet host that drops TCP and ICMP but answers ARP is in the table by
/// now. An entry confirmed seconds ago is reported at once: one the
/// kernel marks reachable (Linux, Windows), or one missing from
/// `known_before`, the table as it was before the sweep, so the kernel
/// resolved it during this scan. That is the only sign of it on macOS,
/// whose table keeps no reachability state. Any other entry is pinged
/// once first: entries linger up to ~20min after a host leaves, so an
/// old one alone is not proof. Needs no privileges and spawns nothing;
/// the table is read natively (readNeighbors). Without `known_before`
/// (it could not be read), every entry counts as old.
fn harvestArp(shares: Discovery, first_ip: [4]u8, last_ip: [4]u8, known_before: ?[]const c_bindings.Neighbor) void {
    const run = shares.run;
    // No size until the table is read: the display shows just the label.
    run.startPhase(.arp, 0);
    const table = readNeighbors(run, .{}) orelse return;
    defer run.allocator.free(table);

    var candidates: std.ArrayList([4]u8) = .empty;
    defer candidates.deinit(run.allocator);
    for (table) |entry| {
        if (entry.mac) |mac| shares.recordMac(entry.ip, mac);
        if (!utils.ipInRange(entry.ip, first_ip, last_ip)) continue;
        if (shares.isFound(entry.ip)) continue;
        if (entry.state == .reachable or resolvedDuringScan(known_before, table, entry, first_ip, last_ip)) {
            shares.reportHost(entry.ip, .arp);
            continue;
        }
        // A host seen on two interfaces is listed twice; ping it once.
        if (containsIp(candidates.items, entry.ip)) continue;
        candidates.append(run.allocator, entry.ip) catch continue;
    }
    // After a stop request the table above still supplied MACs (reading
    // it is instant), but confirming candidates means another ping wait.
    if (candidates.items.len == 0 or run.stopRequested()) return;

    // One unit per candidate, done once its fate is known: it answered
    // the ping (and is reported "(arp)" right then), or it did not.
    // Windows gives an unanswered candidate a second check (SendARP,
    // below) and counts it once that ends.
    run.startPhase(.arp, candidates.items.len);
    const is_windows = builtin.os.tag == .windows;
    const Confirm = struct {
        discovery: Discovery,
        candidates: []const [4]u8,
        /// Windows: which candidates answered, for the second check.
        answered: []bool,

        pub fn pinged(self: @This(), index: usize, answered: bool) void {
            if (answered) self.discovery.reportHost(self.candidates[index], .arp);
            if (is_windows) self.answered[index] = answered;
            if (answered or !is_windows) self.discovery.run.advance();
        }
    };
    const answered = run.allocator.alloc(bool, if (is_windows) candidates.items.len else 0) catch {
        std.debug.print("arp check skipped: {}\n", .{error.OutOfMemory});
        return;
    };
    defer run.allocator.free(answered);
    // Unanswered until the ping says otherwise. A candidate the sweep
    // stopped before pinging gets no SendARP either: forEachParallel
    // starts nothing after a stop request.
    @memset(answered, false);
    pingSweep(run, candidates.items, Confirm{ .discovery = shares, .candidates = candidates.items, .answered = answered }) catch |err| {
        std.debug.print("arp check: ping failed: {}\n", .{err});
        // SendARP needs no ICMP: on Windows every candidate the ping
        // did not confirm still gets it.
        if (comptime !is_windows) return;
    };
    if (comptime !is_windows) return;

    var unconfirmed: std.ArrayList([4]u8) = .empty;
    defer unconfirmed.deinit(run.allocator);
    for (candidates.items, answered) |ip, up| {
        if (!up) unconfirmed.append(run.allocator, ip) catch continue;
    }

    // Hosts that drop pings (firewalled IoT, GL.iNet, TP-Link smart
    // plugs) still answer ARP, and SendARP sends a real request (see
    // resolver.h): a MAC back is proof the host is there now.
    const Check = struct {
        discovery: Discovery,
        targets: []const [4]u8,

        fn each(self: @This(), index: usize) void {
            const ip = self.targets[index];
            if (c_bindings.getMacSendArp(ip)) |mac| {
                self.discovery.recordMac(ip, mac);
                self.discovery.reportHost(ip, .arp);
            }
            self.discovery.run.advance();
        }
    };
    forEachParallel(run, 8, unconfirmed.items.len, Check{ .discovery = shares, .targets = unconfirmed.items });
}

/// Whether `entry`, from `table` (read after the sweep), proves its host
/// answered ARP during this scan: it is missing from `known_before`,
/// the table read before the sweep, so the kernel resolved it since.
/// False when that first read failed, and when another in-range IP has
/// the same MAC (see sharesMac).
pub fn resolvedDuringScan(
    known_before: ?[]const c_bindings.Neighbor,
    table: []const c_bindings.Neighbor,
    entry: c_bindings.Neighbor,
    first_ip: [4]u8,
    last_ip: [4]u8,
) bool {
    const before = known_before orelse return false;
    for (before) |old| {
        if (std.mem.eql(u8, &old.ip, &entry.ip)) return false;
    }
    return !sharesMac(table, entry, first_ip, last_ip);
}

/// Whether another in-range IP in the table has `entry`'s MAC. A router
/// doing proxy ARP answers for every address it routes, so after a
/// sweep each of them would look newly resolved: one device answering
/// for several addresses is no proof of any of them, and they get the
/// ping like old entries.
fn sharesMac(table: []const c_bindings.Neighbor, entry: c_bindings.Neighbor, first_ip: [4]u8, last_ip: [4]u8) bool {
    const mac = entry.mac orelse return false;
    for (table) |other| {
        const other_mac = other.mac orelse continue;
        if (std.mem.eql(u8, &other.ip, &entry.ip) or !utils.ipInRange(other.ip, first_ip, last_ip)) continue;
        if (std.mem.eql(u8, &other_mac, &mac)) return true;
    }
    return false;
}

fn containsIp(ips: []const [4]u8, ip: [4]u8) bool {
    for (ips) |known| {
        if (std.mem.eql(u8, &known, &ip)) return true;
    }
    return false;
}

/// The kernel's IPv4 neighbor table, read natively (see neighbors.h):
/// no `arp -a` or `ip neigh` to spawn, no localized text to parse, and
/// no net-tools needed on Linux. With `--neighbor-table=parent` the
/// parent process is asked for it first (neighbor_table.zig), and the
/// table is read directly only when the parent gives no answer. Null
/// when it cannot be read; then discovery just ends after the TCP
/// sweep. `quiet` leaves out the reasons on stderr, for a read that
/// another one repeats later.
///
/// macOS 27 hides the table unless `ns` is codesigned with a
/// reverse-DNS identifier (build.zig does that) and has a shell, not
/// another third-party program, as its parent.
fn readNeighbors(run: Run, options: struct { quiet: bool = false }) ?[]c_bindings.Neighbor {
    if (run.neighbor_parent) |parent| {
        if (parent.request(run.allocator, run.io, run.stdout_mutex)) |table| return table;
    }
    const table = c_bindings.dumpNeighbors(run.allocator) orelse {
        if (!options.quiet) std.debug.print("arp harvest skipped: cannot read the neighbor table\n", .{});
        return null;
    };
    // A LAN host always has at least its gateway in the table, so empty
    // means macOS filtered it: say why the MAC column and quiet-host
    // harvest will be blank instead of failing silently.
    if (builtin.os.tag == .macos and table.len == 0 and !options.quiet) {
        std.debug.print("arp table is empty: macOS hides it unless ns is codesigned with an " ++
            "identifier (`zig build` on a Mac does this) and launched directly from a shell; " ++
            "MAC addresses, manufacturers and quiet hosts will be missing\n", .{});
    }
    return table;
}
