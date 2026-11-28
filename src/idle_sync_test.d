//    Fairy: Flexible Analysis of Ionizing Radiation Yields
//    Copyright (C) 2019-2026 Michael Reese

//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.

//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.

//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

// End-to-end: confirms run_elder()'s own idle loop (elder_support.d's
// own doc comment on its "if (paused || done)" branch's
// engine.syncConditions() call) really does persist a gate edit made
// AFTER the data source is exhausted - not just that it compiles.
//
// Deliberately a STANDALONE program (plain main(), its own `-main`,
// never `-unittest`), not a unittest{} block inside elder_support.d
// itself (where this lived first): spawning a real, long-lived
// std.concurrency thread from INSIDE a `dmd -unittest -main`-combined
// test binary (make test-elder-support's own one process running
// every unittest{} block from every transitively-imported module)
// throws std.concurrency.OwnerTerminated the first time run_elder()'s
// own background thread calls receiveTimeout() - druntime's own
// unittest runner doesn't keep the "owner" thread std.concurrency
// expects alive/registered the way an ordinary, single-main() program
// does. An ordinary program has no such conflict.
module idle_sync_test;

import elder_support;
import gate : Gate1D;
import std.concurrency : spawn, send, receive, thisTid;
import std.file : write, remove, readText, exists;
import std.algorithm : canFind;
import std.stdio : writeln, stderr;
import core.thread : Thread;
import core.time : msecs;

void fail(string msg)
{
    stderr.writeln("FAILED: ", msg);
    import core.stdc.stdlib : exit;
    exit(1);
}

void main()
{
    if ("gate.json".exists)
        remove("gate.json"); // keep this test deterministic across runs

    immutable configPath = "/tmp/elder_idle_sync_test.config";
    write(configPath, `
using example;
using std;

source feed example.ReplaySource(777);

subevent stitched
    subevent_identifier 777;
    module unpacker example.RawUnpacker();
end

processor gate std.condition_window1d()
    x <- stitched.unpacker.word_count;
    histogram x | condition 10,0,10;
end
`);
    scope(exit) remove(configPath);

    string[] noSources;
    auto tid = spawn(&run_elder, thisTid, configPath, noSources.idup);

    // elder_conditions_1D itself (elder_support.d's own module-level
    // array) is deliberately NOT read here - it's thread-local, and
    // correctly so: run_elder() runs on its OWN spawned thread, and
    // every real reader of a Gate1D (the GUI's own main thread,
    // same as this test's) only ever gets one via the
    // MsgCondition1DCreate message below, which carries a `shared`
    // reference out - never by reaching into that array directly
    // from a different thread.
    //
    // Engine construction sends that message - and, for this
    // config's own histogram, a MsgHist1dCreate too - BEFORE
    // run_elder()'s own startup MsgAck; receiveOnly!T() (unlike
    // receive()) would error on the very first message not being
    // exactly T instead of skipping past it, so this loop uses plain
    // receive() (same as ui.d's own real "elder start" command
    // handler) until the startup MsgAck itself arrives, capturing the
    // gate along the way and leaving every other message type
    // (MsgHist1dCreate, ...) queued and unread - harmless, nothing
    // later in this short-lived program will ever be confused by it.
    shared Gate1D sharedGate;
    bool started = false;
    while (!started)
        receive(
            (MsgCondition1DCreate msg) { sharedGate = msg.gate; },
            (MsgAck msg) { started = true; },
        );
    auto gate = cast(Gate1D) sharedGate;
    if (gate is null)
        fail("expected the gate processor's own MsgCondition1DCreate to have arrived before the startup MsgAck");

    // ReplaySource's own "handful of fixed events" processes near-
    // instantly (the loop's own receiveTimeout is Duration.zero while
    // there's still real data) - this margin is just for the idle
    // loop to have visibly taken over by the time the edit below
    // happens, not a tight race against it.
    Thread.sleep(50.msecs);

    // simulate the user dragging the gate's edges in the GUI - but
    // this time with no further event ever coming, the ONLY way this
    // can reach gate.json at all is the idle loop's own
    // engine.syncConditions() call.
    gate.data.min = 2.0;
    gate.data.max = 8.0;

    // The idle loop's own 100.msecs receiveTimeout pace, plus margin.
    Thread.sleep(250.msecs);

    send(tid, MsgStop());
    receive((MsgAck msg) {}); // stopped

    if (!"gate.json".exists)
        fail("expected the idle loop to have written gate.json - no event ever reached it otherwise");
    auto contents = readText("gate.json");
    if (!contents.canFind("2.0") || !contents.canFind("8.0"))
        fail("expected the gate edit made AFTER the source was exhausted to have been persisted while idle, got: " ~ contents);
    remove("gate.json");

    writeln("idle-loop condition sync verified: a gate edit made after the data source was exhausted was persisted with no further event");
}
