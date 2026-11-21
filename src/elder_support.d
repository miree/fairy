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

// elder's own analog of elderpt.d (see that module for the original it's
// modeled after). A first cut, deliberately scoped to 1D histograms only
// (elder.viz_connector also supports 2D histograms and Window1D
// conditions - left out here, not because the boundary can't do it, but
// because this is meant to get elder usable from fairy quickly; adding
// them later is the same shape as hist1dCreate/hist1dFill below).
//
// Three things simpler here than in elderpt.d, all consequences of how
// elder itself is built, not arbitrary omissions:
//   - elder is a D library, not a separate C++ shared object - this
//     module just imports elder.engine/elder.viz_connector/
//     elder.dsl.loader directly (compiled straight into fairy, via the
//     "elder" submodule) instead of declaring extern(C) bindings to a
//     pragma(lib)-linked .so the way elderpt.d has to.
//   - elder's own VizConnector (elder.viz_connector) is a plain
//     extern(C) struct of function pointers the Engine is handed
//     directly, registered once - no separate "interface create/
//     destroy" handle pair like elder_pt_interface_create()/_destroy().
//   - elder's own `source` statement means the .config file carries its
//     own data feed (e.g. a real MBSSource, same MBS listmode/stream
//     data elderpt.d's run_elderpt() reads itself, below) - so this
//     module never touches MbsAPI at all. Driving the analysis is just
//     Engine.runOnce() in a loop; elder.engine's own doc comment on
//     runOnce() explains why that's a separate public method from
//     run() - exactly so an interactive host like this one can check
//     for pause/stop/rate messages between rounds, the same place
//     run_elderpt() checks its own messages once per event.
//
// run_elder() below drives a `source`-declaring config exactly that
// way. A config with NO `source` is driven differently, not refused:
// elder.engine's own contract for that case is "the host pushes
// external input, then calls clearAll()+step() itself" - this host
// has no external input to push, so it just calls clearAll()+step()
// with nothing pushed, forever, until stopped. That's exactly right
// for a self-sufficient processor needing no raw data at all (e.g.
// plugins/example_d's RandomNumberGenerator) - every ordinary
// processor's wires/process() already runs inside step() regardless
// of whether anything was pushed that tick.
module elder_support;
@trusted:

import std.concurrency;
Tid main_thread;

bool running = false;
bool paused  = false;
__gshared bool done = false; // only written by this thread, but may be read by others

import serializeJSON;
struct State {
	@SERIALIZE string configname = "analysis.config";
}
State state;
Tid tid;

// --- the 1D-histogram half of elder.viz_connector.VizConnector ---

import histogram;

Hist1[] elder_histograms_1D;
int elder_histograms_1D_count;
struct MsgHist1dCreate {
	string name;
	shared Hist1 hist;
}

extern(C) int elderHist1dCreate(const char *name, int n_bins, double left, double right)
{
	import std.conv : to;
	int handle = elder_histograms_1D_count++;
	string itemname = name.to!string;
	if (elder_histograms_1D.length <= handle)
		elder_histograms_1D.length = handle + 1;
	elder_histograms_1D[handle] = new Hist1(n_bins, left, right, itemname, true);
	main_thread.send(MsgHist1dCreate(itemname, cast(shared Hist1) elder_histograms_1D[handle]));
	return handle;
}

extern(C) void elderHist1dFill(int handle, double value)
{
	if (handle >= 0 && handle < elder_histograms_1D.length)
		elder_histograms_1D[handle].fill(value, 1.0, false);
}

struct MsgPause {}
struct MsgContinue {}
struct MsgStop {}
struct MsgAck {}
struct MsgErr { string reason; }
struct MsgGetRate {}
struct MsgRate { double rate; }

// Where to look for elder's own plugin .so files (elder.library_loader's
// findLibraryFile()) - the default assumes this is run from an
// "elder/fairy" submodule checkout, with elder's own plugins/ one level
// up. Not configurable from the UI yet (see this module's own doc
// comment on scope) - edit here, or pass your own list if you call
// run_elder() directly, if your layout differs.
immutable string[] defaultLibrarySearchPaths = ["../plugins/mbs", "../plugins/example", "../plugins/example_d", "."];

void run_elder(Tid main_thread_tid, string config_filename)
{
	import elder.dsl.loader : loadConfigFile;
	import elder.engine : Engine;
	import elder.viz_connector : VizConnector, registerVizConnector, unregisterVizConnector;
	import std.datetime.stopwatch;
	import std.stdio : stderr;

	main_thread = main_thread_tid;

	// Registered BEFORE the Engine is even constructed: buildHistogramBinding()
	// (elder.engine's HistogramStmt resolution) calls hist1dCreate() from
	// INSIDE the Engine constructor itself, once per declared histogram -
	// too late to matter once `new Engine(...)` has already returned.
	VizConnector connector;
	connector.hist1dCreate = &elderHist1dCreate;
	connector.hist1dFill = &elderHist1dFill;
	registerVizConnector(connector);
	scope(exit) unregisterVizConnector();

	Engine engine;
	try
	{
		auto file = loadConfigFile(config_filename);
		engine = new Engine(file, defaultLibrarySearchPaths);
	}
	catch (Exception e)
	{
		stderr.writeln("elder: ", e.msg);
		main_thread.send(MsgErr(e.msg));
		return;
	}

	main_thread.send(MsgAck()); // main thread is waiting for this to see if everything started up properly

	bool stop = false;
	done = false;
	double rate = 0;
	ulong seconds = 0;
	ulong events = 0;
	auto measure_time = StopWatch(AutoStart.yes);

	for (ulong i = 0; ; ++i)
	{
		ulong new_seconds = measure_time.peek.total!"seconds";
		if (new_seconds > seconds)
		{
			rate = (i - events) / (new_seconds - seconds);
			events = i;
			seconds = new_seconds;
		}
		if (paused || done)
		{
			--i; // don't count idle rounds into the "rate" number
		}
		else if (engine.hasSources())
		{
			done = !engine.runOnce();
			if (done)
				--i; // the round that found "no more events" isn't a real event either
		}
		else
		{
			// No `source` declared - elder.engine's own doc comment on
			// hasSources() says a config like this was always meant to
			// be driven by the host calling clearAll()+step() itself,
			// pushing external input before each step(); this host
			// has no external input to push, so it just ticks the
			// ordinary processor graph forever instead - exactly right
			// for a self-sufficient processor that needs no raw data
			// at all (e.g. plugins/example_d's RandomNumberGenerator),
			// and harmless (if pointless) for a config with nothing to
			// tick. Never sets `done` - runs until explicitly stopped.
			engine.clearAll();
			engine.step();
		}
		receiveTimeout((paused || done) ? 100.msecs : Duration.zero,
			(MsgPause    msg) { paused = true;  main_thread.send(MsgAck()); },
			(MsgContinue msg) { paused = false; main_thread.send(MsgAck()); },
			(MsgStop     msg) { paused = false; stop = true; done = false; },
			(MsgGetRate  msg) { main_thread.send(MsgRate(rate)); }
		);
		if (stop)
			break;
	}

	engine.shutdown();
	main_thread.send(MsgAck());
}
