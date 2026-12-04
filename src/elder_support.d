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
// modeled after). Implements the whole of elder.viz_connector.VizConnector
// - 1D/2D histograms and Window1D/Window2D/Polygon2D conditions - same
// shape throughout: create on the background thread, message the
// result over to the main thread (which owns the actual Hist1/Hist2/
// Gate1D/Gate2D/PolyGate item and its GUI representation), fill/read-
// back directly from the background thread with no locking (same
// unsynchronized-write design elderpt.d's own
// hist1d_fill/hist2d_fill/cond1d_get/cond2d_get already use - see the
// project discussion for why that's intentional, not an oversight).
//
// Two things simpler here than in elderpt.d, both consequences of how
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
//
// run_elder() below drives a config THREE different ways, picked per
// run (not mutually exclusive by any enforced rule - the caller just
// decides what makes sense for a given config):
//   - `mbsSources` given (non-empty): fairy itself opens and reads the
//     named MBS listmode file(s)/stream, exactly like elderpt.d's own
//     run_elderpt() does (same MbsAPI calls, same open_elder_mbs_source()
//     helper below, ported line-for-line), and hands each MBS event's
//     own subevents to the Engine via injectEvent() - elder's own
//     equivalent of elderpt's "a Source, or any process(), can inject
//     an event" primitive (elder.engine's own doc comment), here used
//     from OUTSIDE the Engine entirely, the same role a Source plugin
//     would otherwise play. This is the one fairy is actually FOR -
//     quick iteration against a GUI-chosen file/stream without
//     touching the .config at all; see this module's own
//     parseMbsSubevents() doc comment for the one deliberate
//     simplification relative to elderpt.d's own version.
//   - no `mbsSources`, but the config declares its own `source`
//     statement: driven by Engine.runOnce() in a loop - elder.engine's
//     own doc comment on runOnce() explains why that's a separate
//     public method from run(), exactly so an interactive host like
//     this one can check for pause/stop/rate messages between rounds,
//     the same place run_elderpt() checks its own messages once per
//     event. This is elder_specs.md's own "self-contained config" idea
//     - meant for archiving a complete, reproducible analysis, or for
//     a machine with none of fairy's own source-picking infrastructure
//     at all - a real alternative to the above, not a fallback for it.
//   - neither: elder.engine's own contract for a config with no
//     `source` at all is "the host pushes external input, then calls
//     clearAll()+step() itself" - this host has no external input to
//     push in that case either, so it just calls clearAll()+step()
//     with nothing pushed, forever, until stopped. That's exactly
//     right for a self-sufficient processor needing no raw data at all
//     (e.g. plugins/example_d's RandomNumberGenerator).
module elder_support;
@trusted:

import std.concurrency;
import mbsapi_import;
import elder.processor : RawSubevent, EventHeader, Value;
Tid main_thread;

bool running = false;
bool paused  = false;
__gshared bool done = false; // only written by this thread, but may be read by others

import serializeJSON;
struct State {
	@SERIALIZE string configname = "analysis.config";
	@SERIALIZE string[] sourcename = [];
	@SERIALIZE bool winopen;
	@SERIALIZE int winpos_x;
	@SERIALIZE int winpos_y;
}
State state;
Tid tid;

// --- the 1D-histogram quarter of elder.viz_connector.VizConnector ---

import histogram;

Hist1[] elder_histograms_1D;
int elder_histograms_1D_count;
struct MsgHist1dCreate {
	string name;
	shared Hist1 hist;
}

//! elder.growable_hist1d asks this once, per histogram, right before
//! it decides what to fill its own never-touched bins with - so its
//! own internal bookkeeping and whatever this returns always agree.
//! Hist1 supports either 0.0 ("zero_init") or double.init/NaN (its
//! own older default, meaningful to its own stats code: a NaN bin is
//! excluded from mean/stddev, a 0.0 one counts as "filled with
//! zero") - elderHist1dCreate below always asks for zero_init=true,
//! so this answers 0.0 to match.
extern(C) double elderHist1dInitialValue() @nogc
{
	return 0.0;
}

//! The axis label a Hist1/Hist2 shows under its own axis: elder
//! passes the .config's `histogram value("axis-name")` label, falling
//! back to the channel's own name (elderpt's own convention), and
//! null/"" only when there's genuinely no name to offer - the item's
//! own name stands in for that.
private string elderAxisLabel(const char* axis, string fallback)
{
	import std.conv : to;
	if (axis is null || axis[0] == '\0')
		return fallback;
	return axis.to!string;
}

extern(C) int elderHist1dCreate(const char *name, const char *axis, int n_bins, double left, double right)
{
	import std.conv : to;
	int handle = elder_histograms_1D_count++;
	string itemname = name.to!string;
	if (elder_histograms_1D.length <= handle)
		elder_histograms_1D.length = handle + 1;
	elder_histograms_1D[handle] = new Hist1(n_bins, left, right, elderAxisLabel(axis, itemname), true);
	main_thread.send(MsgHist1dCreate(itemname, cast(shared Hist1) elder_histograms_1D[handle]));
	return handle;
}

extern(C) void elderHist1dFill(int handle, double value) @nogc
{
	if (handle >= 0 && handle < elder_histograms_1D.length)
		elder_histograms_1D[handle].fill(value, 1.0, false);
}

//! elder.growable_hist1d's own auto-ranging calls this only when the
//! range itself just changed (a new value landed outside the current
//! bins, requiring a doubling - see its own doc comment) - NOT every
//! event, so this doesn't need @nogc the way elderHist1dFill does.
//! `bins` is elder's own already-rebinned copy; this just adopts it.
//!
//! Sent as a MESSAGE, applied on the MAIN thread - unlike
//! elderHist1dFill()'s own direct, unsynchronized mutation of the
//! SAME shared Hist1 the main thread concurrently renders (this
//! module's own top-of-file doc comment: deliberately fine for an
//! ordinary fill(), since one bin being off by a count or two is
//! never visible). A wholesale setBins() replaces EVERY bin at once -
//! a waveform/picture (engine.d's own WaveformBinding/PictureBinding,
//! or their indexedList-expanded groups) is exactly the "complete
//! entity" the user described: the main thread must never render it
//! half-updated. elderpt's own real fairy integration (elderpt.d's
//! trace_set_value()) drew this same line for its own waveforms -
//! buffering a whole trace privately, then sending it as ONE message
//! only once complete - just via a second, un-shared Hist1 rather
//! than this module's own simpler "send the already-complete array
//! straight through" shape, since elder's own hist1dSetBins is always
//! handed the whole new content in one call to begin with (never
//! fills bin by bin the way the real TraceFiller did). The rare
//! growable-histogram rebin case rides along for free, for the same
//! reason - every bin changes there too, not just a waveform/picture's.
struct MsgHist1dSetBins
{
	shared Hist1 hist;
	immutable(double)[] bins;
	double left, right;
}
extern(C) void elderHist1dSetBins(int handle, int nbins, double left, double right, const double* bins)
{
	if (handle < 0 || handle >= elder_histograms_1D.length)
		return;
	main_thread.send(MsgHist1dSetBins(cast(shared Hist1) elder_histograms_1D[handle], bins[0 .. nbins].idup, left, right));
}

// --- the 2D-histogram quarter ---

Hist2[] elder_histograms_2D;
int elder_histograms_2D_count;
struct MsgHist2dCreate {
	string name;
	shared Hist2 hist;
}

//! Same idea as elderHist1dInitialValue() above. Hist2 has no
//! zero_init flag at all yet - its bins are always double.init/NaN
//! until a real fill touches them - so this answers that, and
//! elderHist2dCreate below leaves Hist2's own `initial` constructor
//! argument at its default (double.init) to match.
extern(C) double elderHist2dInitialValue() @nogc
{
	return double.init;
}

extern(C) int elderHist2dCreate(const char* name, const char* axis1, int n_bins_x, double left_x, double right_x,
	const char* axis2, int n_bins_y, double left_y, double right_y)
{
	import std.conv : to;
	int handle = elder_histograms_2D_count++;
	string itemname = name.to!string;
	if (elder_histograms_2D.length <= handle)
		elder_histograms_2D.length = handle + 1;
	// elder.viz_connector's hist2dCreate carries a per-axis name
	// (axis1/axis2 - the two LabeledRef labels from the .config,
	// elderpt's own hist2d_create() shape), each falling back to the
	// combined item name only when null/empty.
	elder_histograms_2D[handle] = new Hist2(n_bins_x, n_bins_y, left_x, right_x,
		elderAxisLabel(axis1, itemname), left_y, right_y, elderAxisLabel(axis2, itemname));
	main_thread.send(MsgHist2dCreate(itemname, cast(shared Hist2) elder_histograms_2D[handle]));
	return handle;
}

extern(C) void elderHist2dFill(int handle, double x, double y) @nogc
{
	if (handle >= 0 && handle < elder_histograms_2D.length)
		elder_histograms_2D[handle].fill(x, y, 1.0, false);
}

//! elder.growable_hist2d's own auto-ranging calls this only when
//! either axis's range just changed - NOT every event, so this
//! doesn't need @nogc the way elderHist2dFill does. `bins` is
//! elder's own already-rebinned copy (row-major, y*nbinsX+x); this
//! just adopts it.
//!
//! Sent as a message, applied on the main thread - same reasoning as
//! elderHist1dSetBins()'s own doc comment just above (a 2D picture is
//! exactly as much a "complete entity" as a 1D waveform).
struct MsgHist2dSetBins
{
	shared Hist2 hist;
	immutable(double)[] bins;
	double leftX, rightX, leftY, rightY;
}
extern(C) void elderHist2dSetBins(int handle, int nbinsX, double leftX, double rightX,
	int nbinsY, double leftY, double rightY, const double* bins)
{
	if (handle < 0 || handle >= elder_histograms_2D.length)
		return;
	main_thread.send(MsgHist2dSetBins(cast(shared Hist2) elder_histograms_2D[handle],
		bins[0 .. nbinsX * nbinsY].idup, leftX, rightX, leftY, rightY));
}

// --- the Window1D-condition quarter ---

import gate;

Gate1D[] elder_conditions_1D;
struct MsgCondition1DCreate {
	string name;
	shared Gate1D gate;
}

extern(C) int elderCondition1dCreate(const char* name, int histHandle, double initialLeft, double initialRight)
{
	import std.conv : to;
	int handle = cast(int) elder_conditions_1D.length;
	string itemname = name.to!string;
	elder_conditions_1D ~= new Gate1D(initialLeft, initialRight, 0); // direction 0 = x-direction, same as elderpt.d's own cond1d_create()
	main_thread.send(MsgCondition1DCreate(itemname, cast(shared Gate1D) elder_conditions_1D[handle]));
	return handle;
}

//! Reads back whatever the user may have just dragged in the GUI -
//! elder.engine's own fillHistogramsAndSyncConditions() calls this
//! once per processor pass and writes the result into the owning
//! processor's own condition storage if it changed.
extern(C) void elderCondition1dGetBounds(int handle, double* outLeft, double* outRight) @nogc
{
	if (handle < 0 || handle >= elder_conditions_1D.length)
		return;
	*outLeft = elder_conditions_1D[handle].data.min;
	*outRight = elder_conditions_1D[handle].data.max;
}

// --- the Window2D-condition quarter - same shape as the 1D pair
// above, using Gate2D (its own xmin/xmax/ymin/ymax - elder's own
// left/right/bottom/top map onto those directly) instead of Gate1D.
// This is the same num_points==4 case elderpt.d's own real
// cond2d_create()/cond2d_get() handle; num_points>4 (a polygon) is
// the Polygon2D quarter further below instead. ---

Gate2D[] elder_conditions_2D;
struct MsgCondition2DCreate {
	string name;
	shared Gate2D gate;
}

extern(C) int elderCondition2dCreate(const char* name, int histHandle,
	double initialLeft, double initialRight, double initialBottom, double initialTop)
{
	import std.conv : to;
	int handle = cast(int) elder_conditions_2D.length;
	string itemname = name.to!string;
	elder_conditions_2D ~= new Gate2D(initialLeft, initialRight, initialBottom, initialTop);
	main_thread.send(MsgCondition2DCreate(itemname, cast(shared Gate2D) elder_conditions_2D[handle]));
	return handle;
}

extern(C) void elderCondition2dGetBounds(int handle, double* outLeft, double* outRight, double* outBottom, double* outTop) @nogc
{
	if (handle < 0 || handle >= elder_conditions_2D.length)
		return;
	*outLeft = elder_conditions_2D[handle].data.xmin;
	*outRight = elder_conditions_2D[handle].data.xmax;
	*outBottom = elder_conditions_2D[handle].data.ymin;
	*outTop = elder_conditions_2D[handle].data.ymax;
}

// --- the Polygon2D-condition quarter - uses PolyGate (its own
// variable-length data.points, a double[2][]) instead of a fixed-size
// Gate. This is the num_points>4 case elderpt.d's own real
// cond2d_create()/cond2d_get() handle (there, the SAME pair of
// functions dispatches on num_points; elder.viz_connector instead
// gives Polygon2D its own dedicated pair, since it's a genuinely
// different shape - variable count - not just a bigger fixed one).
//
// The vertex COUNT, not just each vertex's own position, can change
// from fairy's own real GUI: PolyGate.add_or_remove_point() (gate.d)
// lets the user insert a vertex (double-click a highlighted edge) or
// remove one (minimum 3 enforced) interactively, not just drag
// existing ones. elderConditionPolygonPointCount() always reports
// PolyGate's own CURRENT length, so elder.engine's own
// fillHistogramsAndSyncConditions() picks up a grow or a shrink
// exactly like a position-only edit - see that function's own doc
// comment in engine.d for how it resizes the owning processor's own
// condition storage to match before writing the new positions.

PolyGate[] elder_conditions_polygon;
struct MsgConditionPolygonCreate {
	string name;
	shared PolyGate gate;
}

extern(C) int elderConditionPolygonCreate(const char* name, int histHandle, int numPoints, const double* points)
{
	import std.conv : to;
	int handle = cast(int) elder_conditions_polygon.length;
	string itemname = name.to!string;
	double[2][] initialPoints;
	foreach (i; 0 .. numPoints)
		initialPoints ~= [points[2 * i], points[2 * i + 1]];
	elder_conditions_polygon ~= new PolyGate(initialPoints);
	main_thread.send(MsgConditionPolygonCreate(itemname, cast(shared PolyGate) elder_conditions_polygon[handle]));
	return handle;
}

extern(C) int elderConditionPolygonPointCount(int handle)
{
	if (handle < 0 || handle >= elder_conditions_polygon.length)
		return -1;
	return cast(int) elder_conditions_polygon[handle].data.points.length;
}

extern(C) void elderConditionPolygonGetBounds(int handle, double* outPoints)
{
	if (handle < 0 || handle >= elder_conditions_polygon.length)
		return;
	foreach (i, p; elder_conditions_polygon[handle].data.points)
	{
		outPoints[2 * i] = p[0];
		outPoints[2 * i + 1] = p[1];
	}
}

// --- the Threshold-condition quarter - no elderpt equivalent at all
// (elder.processor's own ConditionKind::Threshold doc comment: no
// elderpt original). Realized as an ordinary fairy `value.Value`
// marker (the same draggable line item the UI's own "value" console
// command creates - ui.d's own value()) rather than a dedicated Gate
// class, since a Threshold condition IS exactly that: one draggable
// line at a single level, nothing like a two-sided Gate1D's own
// min/max pair.
//
// dimension defaults to 1 (y-axis, a HORIZONTAL line) - deliberately
// NOT Gate1D's own x-axis convention above. The motivating use case
// (ConditionKind's own doc comment: an oscilloscope-like waveform
// trigger) plots a waveform with time on x and amplitude on y; the
// trigger level is a level the AMPLITUDE crosses, so it belongs on
// the y-axis, spanning the full x-range - exactly what
// ValueVisualizer.draw()'s own dimension==1 branch already draws.
//
// edge has no dedicated widget of its own - Value's own Data struct
// (value.d) has only {dimension, value, text}, and growing a third,
// generically-reused item type just for this one condition kind
// would be the wrong layering (ConditionKind::Threshold's own "why"
// is specific to elder, not to fairy's own generic marker). Instead,
// `text` - already an ordinary @EDITABLE string, already drawn right
// next to the line (ValueVisualizer.draw()) - doubles as the edge
// control: "rising", "falling", or "rising or falling", editable the
// exact same way any other Value's label is (the properties window's
// own generic string-field widget), and read back by
// elderConditionThresholdGetBounds() below as 1.0/-1.0/0.0
// respectively (elder's own Processor::conditionValid() convention -
// ConditionKind's own doc comment in processor.hpp). This is NOT the
// condition's own display NAME (that's `msg.name`, handled by
// fairy.d's own add_item() exactly like every other condition
// quarter - a Value's session identity and its on-canvas text label
// are already two separate things, ui.d's own value() command's
// `text` parameter is this same label).
// Renamed on import: this module already has elder.processor's own
// (unrelated) Value in scope - the {whole,frac} precise-number ABI
// struct every ordinary channel carries (`import elder.processor :
// ..., Value;` at the top of this file) - so fairy's own value.Value
// needs a distinct local name to avoid colliding with it.
import value : ValueMarker = Value;

ValueMarker[] elder_conditions_threshold;
struct MsgConditionThresholdCreate {
	string name;
	shared ValueMarker val;
}

//! Elder's own three edge kinds (1.0/-1.0/0.0 - ConditionKind's own
//! doc comment in processor.hpp), as the label shown right next to
//! the line AND the editable text this quarter reads edge back from.
private string edgeText(double edge)
{
	if (edge < 0.0) return "falling";
	if (edge > 0.0) return "rising";
	return "rising or falling";
}

extern(C) int elderConditionThresholdCreate(const char* name, int histHandle, double initialLevel, double initialEdge)
{
	import std.conv : to;
	int handle = cast(int) elder_conditions_threshold.length;
	string itemname = name.to!string;
	elder_conditions_threshold ~= new ValueMarker(initialLevel, 1, edgeText(initialEdge));
	main_thread.send(MsgConditionThresholdCreate(itemname, cast(shared ValueMarker) elder_conditions_threshold[handle]));
	return handle;
}

//! `text` (trimmed of plain spaces/tabs, compared ASCII-case-
//! insensitively) against each of edgeText()'s own three labels, with
//! no allocation - the @nogc contract elder.viz_connector.
//! VizConnector's own conditionThresholdGetBounds function pointer
//! requires (same as every other *GetBounds in this module) rules out
//! std.string's own strip()/toLower() (allocate for a non-ASCII
//! string). Falls back to 1.0 ("rising") for anything that isn't
//! exactly "falling" or "rising or falling" once trimmed/case-folded
//! - including "rising" itself, and any text a user typed that isn't
//! one of the three recognized labels - matching elder's own numeric
//! default edge (processor.cpp's own defaultConditionValues(), {0.5,
//! 1.0}).
private double parseEdgeText(string text) @nogc @safe pure nothrow
{
	import std.ascii : asciiToLower = toLower;
	size_t b = 0, e = text.length;
	while (b < e && (text[b] == ' ' || text[b] == '\t')) b++;
	while (e > b && (text[e - 1] == ' ' || text[e - 1] == '\t')) e--;

	bool equalsCI(string word) @nogc @safe pure nothrow
	{
		if (e - b != word.length)
			return false;
		foreach (i; 0 .. word.length)
			if (asciiToLower(text[b + i]) != word[i])
				return false;
		return true;
	}

	if (equalsCI("falling")) return -1.0;
	if (equalsCI("rising or falling")) return 0.0;
	return 1.0;
}

//! Same read-back role as elderCondition1dGetBounds() above: `value`
//! is the line's own current (possibly just-dragged) position; edge
//! is parsed back out of `text` via parseEdgeText() above.
extern(C) void elderConditionThresholdGetBounds(int handle, double* outLevel, double* outEdge) @nogc
{
	if (handle < 0 || handle >= elder_conditions_threshold.length)
		return;
	*outLevel = elder_conditions_threshold[handle].data.value;
	*outEdge = parseEdgeText(elder_conditions_threshold[handle].data.text);
}

struct MsgPause {}
struct MsgContinue {}
struct MsgStop {}
struct MsgAck {}
struct MsgErr { string reason; }
struct MsgGetRate {}
struct MsgRate { double rate; }
struct MsgGetCurrentSource {}
struct MsgCurrentSource { string name; }

//! The last failure that stopped event processing ("" = never) - kept
//! so the GUI's own "elder status" command can still tell the user WHY
//! analysis stopped after the console output has scrolled away.
//! Written by the worker thread only, read by others (the same
//! one-way pattern as `done` above).
__gshared string lastError;

//! One exception escaped a single call into the Engine while
//! processing events. Reporting it (console + `lastError`, which
//! "elder status" surfaces) and pausing - rather than just letting it
//! escape run_elder() - keeps a single data-dependent failure from
//! taking the whole analysis down with it: the offending event is
//! simply skipped, and the thread stays alive to answer pause/
//! continue/stop. (This is exactly how the run_0537.lmd ArrayIndexError
//! used to present itself before every Engine call got its own guard
//! like this one: "analysis silently stops mid-run", freeze on pause.)
//!
//! Deliberately does NOT also send an unsolicited MsgErr to
//! main_thread here, unlike runElderGuarded()'s own last-resort catch
//! below: nothing is necessarily blocked in a receive() waiting for
//! one at this exact moment (the whole point of catching here is that
//! the loop keeps running), so a message sent now would just sit in
//! the GUI thread's mailbox until some LATER, unrelated command's own
//! receive() call picks it up first - misattributing this failure to
//! whatever the user happens to do next. `lastError` (polled, not
//! pushed) has no such ordering problem.
private void reportWorkerFailure(Throwable t)
{
	import std.stdio : stderr;
	import std.format : format;
	string where = t.file.length ? format("%s(%d): ", t.file, cast(int) t.line) : "";
	lastError = where.length ? where ~ t.msg : t.msg;
	stderr.writeln("elder: analysis stopped on error: ", lastError);
	paused = true; // the idle branch below keeps pumping messages
}

// --- fairy-supplied MBS data: ported from elderpt.d's own real
// run_elderpt(), reusing the exact same MbsAPI calls (mbsapi_import,
// fairy's own existing ImportC binding - see this module's own doc
// comment) and the exact same open_mbs_source() helper almost
// unchanged (only its name, and dropping one genuinely dead local
// (elderpt.d's own `zipped` flag is written but never read anywhere
// in that function either) - everything else, including the MBS
// source-type-prefix dispatch and the ".lmd.gz" transparent-gunzip-
// to-/tmp dance, is copied as-is: it's real, working logic this
// module has no reason to redo from scratch. ---

//! Opens one MBS source descriptor (a bare filename, a ".lmd"/".lmd.gz"
//! name, or a "kind:name" pair - "file"/"stream"/"trans"/"event"/
//! "revserv") into `mbs`, returning the (possibly gunzip-staged, as
//! `/tmp/current.lmd`) name actually opened, or null on failure -
//! elderpt.d's own real open_mbs_source(), unchanged in behavior.
//! `activeSource` (what the GUI's own "Running <name>"/MsgCurrentSource
//! reports) is set to the ORIGINAL name the user chose, even for a
//! gunzipped file (not the "/tmp/current.lmd" staging name).
private string openElderMbsSource(s_evt_channel* mbs, string mbsSource, ref string activeSource)
{
	enum GETEVT_FILE    = 1;
	enum GETEVT_STREAM  = 2;
	enum GETEVT_TRANS   = 3;
	enum GETEVT_EVENT   = 4;
	enum GETEVT_REVSERV = 5;
	enum GETEVT_SUCCESS = 0;

	if (mbsSource is null || mbsSource.length == 0)
		return null;

	import std.stdio, std.algorithm, std.array, std.string;
	writeln("mbs_source: ", mbsSource);
	int source_type = GETEVT_STREAM; // stream server is the default
	if (mbsSource.canFind(':')) {
		auto parts = mbsSource.split(':');
		if (parts[0] == "file")         source_type = GETEVT_FILE;
		else if (parts[0] == "stream")  source_type = GETEVT_STREAM;
		else if (parts[0] == "trans")   source_type = GETEVT_TRANS;
		else if (parts[0] == "event")   source_type = GETEVT_EVENT;
		else if (parts[0] == "revserv") source_type = GETEVT_REVSERV;
		else throw new Exception("unknown source type: " ~ parts[0] ~ ".  Possible source types are: file stream trans event revserv");
		mbsSource = parts[1];
		activeSource = mbsSource;
	} else if (mbsSource.endsWith(".lmd")) {
		source_type = GETEVT_FILE;
		activeSource = mbsSource;
	} else if (mbsSource.endsWith(".lmd.gz")) {
		writeln("zipped lmd file");
		activeSource = mbsSource;
		import std.process;
		auto command = "gunzip -k -c " ~ mbsSource ~ " > /tmp/current.lmd";
		writeln("unzip command: ", command);
		auto unzip = pipeShell(command);
		wait(unzip.pid);
		mbsSource = "/tmp/current.lmd";
		writeln("source name ", mbsSource);
		source_type = GETEVT_FILE;
	}

	char* file_header;
	if (f_evt_get_open(source_type, cast(char*) mbsSource.dup.toStringz, mbs, &file_header, 1, 0) != GETEVT_SUCCESS) {
		writeln("failed to open file '", mbsSource, "'");
		activeSource = null;
		return null;
	}
	writeln("opening file ", mbsSource);
	return mbsSource;
}

//! Walks one raw MBS event's own subevent-header chain - the same
//! walk elderpt.d's own run_elderpt() does inline (the "-2)/2" steps
//! throughout are MBS's own historical 16-bit-"word" to 32-bit-
//! longword conversion, copied verbatim, not re-derived), pulled out
//! into its own function so it can be unit-tested against a synthetic
//! buffer, with no real MbsAPI/file I/O involved. `eventWords` is the
//! WHOLE event buffer including its own 4-word sMbsEventHeader at the
//! front (the caller slices it to exactly `(header.iWords-2)/2` words
//! first, matching elderpt.d's own `event_size` bound) - the first
//! subevent header starts at word index 4, same as there.
//!
//! The one deliberate difference from elderpt.d's own version: each
//! RawSubevent's `subeventId` is the RAW, UNDECOMPOSED
//! sMbsSubeventHeader.iSubeventID (procid in the low 16 bits, subcrate
//! in the next byte, control in the high byte - that header's own doc
//! comment) - elderpt.d instead splits this into three separate
//! fields and compares only procid against each crate's own, a
//! comparison baked into elderpt's own C++ core. Elder's own
//! `subevent_mask` (elder.dsl.ast's own SubeventMaskStmt doc comment)
//! lets a .config pick out whichever bits actually matter for
//! routing - typically `subevent_mask 0x0000ffff;` to match on procid
//! only, reproducing elderpt's own behavior - so there's nothing to
//! decompose here at all; the whole word is handed over unchanged.
void parseMbsSubevents(const(uint)[] eventWords, ref RawSubevent[] out_)
{
	out_.length = 0;
	int eventSize = cast(int) eventWords.length;
	int index = 4; // the first subevent header starts after the 4-word event header
	while (index + 3 <= eventSize) {
		// a subevent header's own 3 words must fit inside the event.
		// The old `index < eventSize` bound accepted a header that the
		// event's own word count already truncated - real data does
		// contain those (run-transition marker events, e.g.
		// run_0537.lmd's event #61987, 176s in: iWords=12, i.e. 5 words
		// total, declaring a subevent whose own header needs words
		// 4..6) - and the `&eventWords[index + 3]` below then indexed
		// this exactly-length slice out of bounds: an ArrayIndexError
		// thrown right inside fairy's analysis thread, which nothing
		// there caught (the real "analysis silently stops mid-run, and
		// the whole app dies once Pause presses its receive()" report).
		auto subeventHeader = cast(const(sMbsSubeventHeader)*)(&eventWords[index]);
		// the same promotion-and-guard elder's own C++ MBSSource
		// (plugins/mbs/mbs_source.cpp's injectFromEventBuffer) does:
		// promote to signed BEFORE the subtraction first - in D's own
		// uint arithmetic here, iWords 0 or 1 underflows (0u-2)/2+3 into
		// a huge unsigned value that reinterprets as a NEGATIVE
		// subeventLength - then never advance on a non-positive one (0
		// would spin this loop forever, negative would walk it backwards
		// just as forever, growing `out_` unboundedly either way).
		long subWords = subeventHeader.iWords;
		int subeventLength = subWords >= 2 ? cast(int)((subWords - 2) / 2) + 3 : 0;
		if (subeventLength <= 0)
			break; // malformed iWords - stop rather than loop forever
		int dataLength = subeventLength - 3;
		// the data pointer, built by arithmetic rather than by indexing
		// the slice: a subevent's data legitimately runs past the
		// event's own word count (MBS's own accounting, exactly as
		// elder's own C++ MBSSource's comment there records it) - the
		// words themselves do exist, in the surrounding MBS buffer, the
		// slice we were handed is just deliberately shorter than that.
		out_ ~= RawSubevent(subeventHeader.iSubeventID, eventWords.ptr + index + 3, dataLength);
		index += subeventLength;
	}
}

unittest
{
	// A synthetic 2-subevent MBS event: a 4-word event header (content
	// irrelevant - parseMbsSubevents() never reads it, only skips past
	// it, same as elderpt.d's own index=4 start) followed by two
	// subevent headers with their own payload words. Numbers chosen to
	// match the real MBS convention exactly (iWords = 2*payloadWords+2),
	// same arithmetic the real sMbsSubeventHeader.iWords values satisfy.
	uint[] eventWords = [
		0, 0, 0, 0,          // event header (4 words, unread)
		6, 0x1234, 0xABCD_1234, 111, 222,  // subevent 0: iWords=6 -> 2 payload words
		4, 0,      0x0000_ABCD, 999,       // subevent 1: iWords=4 -> 1 payload word
	];
	RawSubevent[] subevents;
	parseMbsSubevents(eventWords, subevents);

	assert(subevents.length == 2);
	assert(subevents[0].subeventId == 0xABCD_1234);
	assert(subevents[0].length == 2);
	assert(subevents[0].data[0] == 111 && subevents[0].data[1] == 222);

	assert(subevents[1].subeventId == 0x0000_ABCD);
	assert(subevents[1].length == 1);
	assert(subevents[1].data[0] == 999);

	// called again on a different buffer: `out_` must be cleared, not
	// appended to (the caller reuses the same array every event)
	uint[] oneSubevent = [0, 0, 0, 0, 4, 0, 0x42, 7];
	parseMbsSubevents(oneSubevent, subevents);
	assert(subevents.length == 1 && subevents[0].subeventId == 0x42 && subevents[0].data[0] == 7);

	// the real event #61987 of run_0537.lmd (176s into the file, the one
	// that froze fairy's analysis thread): iWords=12 -> exactly 5 words
	// of event, yet the subevent header at index 4 declares more, i.e.
	// the event's own word count truncates its header mid-word. Must
	// stop cleanly with nothing injected - the OLD `index < eventSize`
	// bound walked into `&eventWords[index + 3]` here and threw
	// ArrayIndexError (bounds-checked D slice) right inside the worker
	// thread: "analysis silently stops mid-run" on exactly this file.
	uint[] truncatedMarker = [12, 0x1_000A, 0x1_0000, 471_997_711, 4];
	parseMbsSubevents(truncatedMarker, subevents);
	assert(subevents.length == 0);

	// iWords = 0: elderpt.d-era C++ arithmetic would give 2 (harmless),
	// but D's own uint arithmetic underflows (0u-2)/2+3 into a huge
	// value that reinterprets as a negative int - the old code's
	// `index += subeventLength` then walked backwards forever. Must
	// stop immediately. (Covers 1 just as well; it's the same underflow.)
	uint[] zeroWordsHeader = [0, 0, 0, 0, 0, 0, 0, 0];
	parseMbsSubevents(zeroWordsHeader, subevents);
	assert(subevents.length == 0);

	// a subevent whose DATA legitimately runs past the event's own word
	// count (the case elder's own C++ MBSSource documents as MBS's own
	// accounting, NOT a bug): 8 words of event, header fully fits, the
	// data's last words lie outside the slice - the pointer must be
	// formed without indexing the slice (never dereferenced here, so
	// the test can check the declared length without reading past it).
	uint[] overrunData = [0, 0, 0, 0, 10, 0x99, 0x1234, 111];
	parseMbsSubevents(overrunData, subevents);
	assert(subevents.length == 1 && subevents[0].subeventId == 0x1234);
	assert(subevents[0].length == 4); // (10-2)/2, reaching 2 words past the slice's end
}

// Where to look for elder's own plugin .so files (elder.library_loader's
// findLibraryFile()) - these defaults assume this is run from an
// "elder/fairy" submodule checkout, with elder's own plugins/ one level
// up. Not configurable from the UI yet (see this module's own doc
// comment on scope) - edit here, or pass your own list if you call
// run_elder() directly, if your layout differs.
//
// An INSTALLED fairy-elder-gtk3 (elder's own `make install-all`,
// plugin .so's in a fixed directory like $HOME/.local/lib that has
// nothing to do with wherever the user happens to run fairy from, or
// with whatever directory their own .config file lives in) still
// works with no change here at all: findLibraryFile() itself now
// checks ELDER_PLUGIN_PATH first (elder.library_loader's own doc
// comment on envSearchPaths()) - centralized in elder, not duplicated
// into every host that embeds it (this used to be fairy's own code;
// moved there so Go4's own TGo4ElderProc, and any future viz tool,
// gets it too, for free). cd-ing into the install directory first
// (the other way to make a bare "." resolve) was considered and
// rejected, since the SAME current working directory doubles as the
// base every relative path INSIDE the .config file (and elder.
// parameter_store's own "<processor>.json" files) resolves against;
// moving it would just trade one broken relative path for another.
immutable string[] defaultLibrarySearchPaths = ["../plugins/mbs", "../plugins/example", "../plugins/example_d", "../plugins/std", "."];

//! The one place in this module that may ever send main_thread an
//! UNSOLICITED message (runElderGuarded()'s own doc comment has the
//! full reasoning for why every OTHER failure path - reportWorkerFailure()
//! included - deliberately does not): everything run_elder() itself
//! can throw that we know about already has its own try/catch,
//! turning a data-dependent failure into a logged, skip-and-continue
//! event instead of letting it escape. This is the last resort for
//! anything that ISN'T already individually guarded - a bug in code
//! this module doesn't yet wrap (parseMbsSubevents()/
//! openElderMbsSource() are not, for instance), an Error neither
//! EngineError nor Exception below catches, or simply a case nobody
//! has hit yet. Confirmed directly, not assumed: fairy's own ui.d
//! starts this thread via `spawn()`, not `spawnLinked()` - an
//! uncaught Throwable in a plain (unlinked) spawned thread is never
//! delivered to the owner at all (a small standalone test: the owner's
//! own receive() call, given literally any handler including one for
//! `Throwable` itself, simply blocks forever - nothing ever arrives).
//! Without this, whichever GUI command happens to be blocked in its
//! own receive() waiting for a reply at the moment this thread dies
//! would hang forever, with no way to ever notice the worker is gone -
//! the original "GUI was fine right up until I pressed pause/stop"
//! report, now closed for every throwing code path at once instead of
//! one call site at a time.
void run_elder(Tid main_thread_tid, string config_filename, const string[] mbsSourcesInit = [])
{
	import std.stdio : stderr;

	main_thread = main_thread_tid;
	try
		runElderGuarded(main_thread_tid, config_filename, mbsSourcesInit);
	catch (Throwable t)
	{
		lastError = t.msg;
		stderr.writeln("elder: fatal error, worker thread exiting: ", t.msg);
		try
			main_thread.send(MsgErr("elder worker thread failed: " ~ t.msg));
		catch (Throwable)
		{
			// the mailbox/owner Tid itself could theoretically be gone
			// too (e.g. the GUI process is already tearing down) -
			// nothing further to do but let this thread end quietly.
		}
	}
}

private void runElderGuarded(Tid main_thread_tid, string config_filename, const string[] mbsSourcesInit)
{
	import elder.dsl.loader : loadConfigFile;
	import elder.engine : Engine, EngineError;
	import elder.viz_connector : VizConnector, registerVizConnector, unregisterVizConnector;
	import std.datetime.stopwatch;
	import std.stdio : stderr;

	main_thread = main_thread_tid;

	// Registered BEFORE the Engine is even constructed: buildHistogramBinding()
	// (elder.engine's HistogramStmt resolution) calls hist1dCreate() from
	// INSIDE the Engine constructor itself, once per declared histogram -
	// too late to matter once `new Engine(...)` has already returned.
	VizConnector connector;
	connector.hist1dInitialValue = &elderHist1dInitialValue;
	connector.hist1dCreate = &elderHist1dCreate;
	connector.hist1dFill = &elderHist1dFill;
	connector.hist1dSetBins = &elderHist1dSetBins;
	connector.hist2dInitialValue = &elderHist2dInitialValue;
	connector.hist2dCreate = &elderHist2dCreate;
	connector.hist2dFill = &elderHist2dFill;
	connector.hist2dSetBins = &elderHist2dSetBins;
	connector.condition1dCreate = &elderCondition1dCreate;
	connector.condition1dGetBounds = &elderCondition1dGetBounds;
	connector.condition2dCreate = &elderCondition2dCreate;
	connector.condition2dGetBounds = &elderCondition2dGetBounds;
	connector.conditionPolygonCreate = &elderConditionPolygonCreate;
	connector.conditionPolygonPointCount = &elderConditionPolygonPointCount;
	connector.conditionPolygonGetBounds = &elderConditionPolygonGetBounds;
	connector.conditionThresholdCreate = &elderConditionThresholdCreate;
	connector.conditionThresholdGetBounds = &elderConditionThresholdGetBounds;
	registerVizConnector(connector);
	scope(exit) unregisterVizConnector();

	Engine engine;
	try
	{
		auto file = loadConfigFile(config_filename);
		engine = new Engine(file, defaultLibrarySearchPaths);
	}
	catch (EngineError e)
	{
		// loadConfigFile() already formats LexError/ParseError/ResolverError
		// as "file:line[:col]: message" itself (see loader.d's ConfigLoadError) -
		// EngineError doesn't carry a file (Engine never sees config_filename),
		// only a line (see engine.d's own doc comment on it), so that
		// prefix is added here instead, the one place that has both.
		import std.format : format;
		string msg = e.line >= 0
			? format("%s:%d: %s", config_filename, e.line, e.msg)
			: format("%s: %s", config_filename, e.msg);
		stderr.writeln("elder: ", msg);
		main_thread.send(MsgErr(msg));
		return;
	}
	catch (Exception e)
	{
		stderr.writeln("elder: ", e.msg);
		main_thread.send(MsgErr(e.msg));
		return;
	}

	main_thread.send(MsgAck()); // main thread is waiting for this to see if everything started up properly

	// Fairy-supplied MBS data (this module's own doc comment, third
	// bullet): opened only now, after the Engine itself is known good -
	// an engine-construction failure above returns before this ever
	// allocates anything to clean up.
	string[] mbsSources = mbsSourcesInit.dup;
	string mbsSource;
	string activeSource;
	s_evt_channel* mbsChannel;
	if (mbsSources.length > 0)
	{
		mbsChannel = f_evt_control();
		mbsSource = openElderMbsSource(mbsChannel, mbsSources[0], activeSource);
	}
	scope(exit) if (mbsChannel !is null)
	{
		f_evt_get_close(mbsChannel);
		import core.stdc.stdlib : free;
		free(mbsChannel);
	}
	RawSubevent[] subevents;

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
			// elderpt.d's own run_elderpt() does the equivalent here
			// (elder_pt_controller_idle(), Controller::idle() -> every
			// processor's own fill_histograms(viscon_interface)) - this
			// loop already never actually stops just because the data
			// source is exhausted (done) or the user paused it, it just
			// switches to idling at a reduced pace (the 100.msecs
			// receiveTimeout below, instead of Duration.zero) - WITHOUT
			// this call, a gate dragged in the GUI after the last event
			// (or while paused) would never be read back or persisted
			// to its own "<processor>.json" at all, no matter how long
			// fairy keeps running, since that only otherwise happens as
			// a side effect of engine.injectEvent()/engine.step()
			// itself processing a new event. engine.syncConditions()
			// (not elderpt's own fill_histograms(), which also re-fills
			// every histogram from whatever stale channel values happen
			// to still be sitting around between events, double-
			// counting them) is the condition-only half of that, for
			// exactly this reason - same mechanism Go4's own
			// TGo4ElderProc uses from a background thread instead,
			// since Go4 has no single, slow-paced idle loop of its own
			// to simply fall through to (Go4/README.md's own "a gate
			// edited in the GUI after the last event is no longer
			// lost" section has the fuller story).
			try
				engine.syncConditions();
			catch (Throwable t) {} // idle rounds must stay alive; any
			                       // real failure was already reported
			                       // by the event-processing catches
			--i; // don't count idle rounds into the "rate" number
		}
		else if (mbsSources.length > 0)
		{
			enum GETEVT_SUCCESS = 0;
			int* eventHeaderPtr, bufferHeaderPtr;
			int result = f_evt_get_event(mbsChannel, &eventHeaderPtr, &bufferHeaderPtr);
			if (result != GETEVT_SUCCESS)
			{
				import std.stdio : writeln;
				writeln("end of file");
				mbsSources = mbsSources[1 .. $];
				// hand the finished file's own fd, read/event buffers
				// (and fLmd control block) back BEFORE opening the next
				// one: f_evt_get_open() happily overwrites
				// l_channel_no/pc_io_buf/pc_evt_buf/pLmd itself without
				// closing or freeing anything, so reopening without
				// this leaked one fd + two buffers per file - measured
				// at exactly one leaked fd per file switch against real
				// data, which is what stopped a long multi-file run
				// dead at the process's fd limit ("analysis stops after
				// ~280 files", with the console's only complaint a
				// single "failed to open file" line).
				f_evt_get_close(mbsChannel);
				mbsSource = mbsSources.length > 0 ? openElderMbsSource(mbsChannel, mbsSources[0], activeSource) : null;
				if (mbsSource is null)
				{
					writeln("all files processed");
					done = true;
				}
				--i; // the round that found "no more events" isn't a real event either
			}
			else
			{
				auto eventHeader = cast(const(sMbsEventHeader)*) eventHeaderPtr;
				auto bufferHeader = cast(const(sMbsBufferHeader)*) bufferHeaderPtr;
				int eventSize = (eventHeader.iWords - 2) / 2; // MBS's own 16-bit-"word" to 32-bit-longword conversion
				auto eventWords = (cast(const(uint)*) eventHeader)[0 .. eventSize];
				parseMbsSubevents(eventWords, subevents);
				// elderpt's own real implicit "event" processor (elderpt::process::Event)
				// exposed equivalents of all three of these as its own output channels,
				// filled from these same headers - elder.event_processor.EventProcessor,
				// the real "event" processor elder.engine.Engine auto-instantiates, is
				// the equivalent ("event.trigger"/"event.number"/"event.event_time",
				// an ORDINARY processor reference - "event.analysis_time" is stamped by
				// Engine itself, not given here). There is no per-event timestamp in
				// the real MBS format, only a per-buffer one (iTimeSpecNanoSec is,
				// despite its name, actually milliseconds - confirmed empirically
				// against real MBS data, same as fairy's own real elderpt.d
				// integration already relies on) - every event sharing a buffer
				// shares its timestamp too.
				EventHeader header;
				// iTrigger packs the real trigger number into its OWN
				// high 16 bits (same convention sMbs.h documents for
				// iType: "low=type, high=subtype") - confirmed against
				// elderpt.d's own real, long-proven handling of this
				// exact field (both of its own two reads: "int
				// event_trigger = (event_header.iTrigger>>16);"). The
				// bare field, with no shift, mixes the real trigger
				// number together with whatever's packed into the low
				// 16 bits - every "event.trigger"-driven decision
				// downstream (elder's own new per-subevent/module/
				// processor `triggers` filter included) would act on
				// a garbled value instead of the real one.
				header.triggerNumber = eventHeader.iTrigger >> 16;
				header.eventNumber = eventHeader.iEventNumber;
				header.eventTime = Value(cast(long) bufferHeader.iTimeSpecSec, bufferHeader.iTimeSpecNanoSec / 1000.0);
				try
					engine.injectEvent(header, subevents);
				catch (Throwable t)
				{
					reportWorkerFailure(t);
					--i; // a round that threw did not complete an event either
				}
			}
		}
		else if (engine.hasSources())
		{
			try
				done = !engine.runOnce();
			catch (Throwable t)
			{
				reportWorkerFailure(t);
				--i; // a round that threw isn't a completed event either
			}
			if (done)
				--i; // the round that found "no more events" isn't a real event either
		}
		else
		{
			// No `source` declared and no MBS data supplied either -
			// elder.engine's own doc comment on hasSources() says a
			// config like this was always meant to be driven by the
			// host calling clearAll()+step() itself, pushing external
			// input before each step(); this host has no external
			// input to push, so it just ticks the ordinary processor
			// graph forever instead - exactly right for a self-
			// sufficient processor that needs no raw data at all (e.g.
			// plugins/example_d's RandomNumberGenerator), and harmless
			// (if pointless) for a config with nothing to tick. Never
			// sets `done` - runs until explicitly stopped.
			engine.clearAll();
			try
				engine.step();
			catch (Throwable t)
			{
				reportWorkerFailure(t);
				--i;
			}
		}
		receiveTimeout((paused || done) ? 100.msecs : Duration.zero,
			(MsgPause            msg) { paused = true;  main_thread.send(MsgAck()); },
			(MsgContinue         msg) { paused = false; main_thread.send(MsgAck()); },
			(MsgStop             msg) { paused = false; stop = true; done = false; },
			(MsgGetRate          msg) { main_thread.send(MsgRate(rate)); },
			(MsgGetCurrentSource msg) { main_thread.send(MsgCurrentSource(activeSource is null ? "" : activeSource.idup)); }
		);
		if (stop)
			break;
	}

	// a failure while finalizing must still not swallow the final ack
	// the GUI's "elder stop"/"elder restart" commands block on -
	// otherwise that receive() hangs the whole app over a cleanup
	// problem it can't do anything about.
	try
	{
		engine.finalizeAll();
		engine.shutdown();
	}
	catch (Throwable t)
		reportWorkerFailure(t);
	main_thread.send(MsgAck());
}

unittest
{
	// Exercises the 2D-histogram and Window1D-condition quarters of
	// VizConnector directly (bypassing elder.engine/the .config parser
	// entirely) - no real plugin, no real Engine needed, just the
	// create/fill/get-bounds functions themselves, called the same way
	// elder.engine would call them through the registered VizConnector.
	import std.concurrency;
	main_thread = thisTid;

	int h2d = elderHist2dCreate("test2d\0".ptr, "x_axis\0".ptr, 5, -10.0, 10.0, "y_axis\0".ptr, 5, -20.0, 20.0);
	assert(h2d >= 0);
	auto created2d = receiveOnly!MsgHist2dCreate();
	assert(created2d.name == "test2d");
	auto hist2d = cast(Hist2) created2d.hist;
	auto snapshot = hist2d.get_data(); // Hist2.data is private - get_data() is the public accessor
	assert(snapshot.bins_x == 5 && snapshot.bins_y == 5);
	assert(snapshot.left == -10.0 && snapshot.right == 10.0);
	assert(snapshot.bottom == -20.0 && snapshot.top == 20.0);
	assert(snapshot.xlabel == "x_axis" && snapshot.ylabel == "y_axis",
		"expected the per-axis names to become the Hist2's own axis labels");

	elderHist2dFill(h2d, 0.0, 0.0); // dead center - must land in the middle bin of both axes
	assert(hist2d.get_data().bins[2 * 5 + 2] == 1.0);

	int cond = elderCondition1dCreate("gate1\0".ptr, h2d, 1.0, 9.0);
	auto createdCond = receiveOnly!MsgCondition1DCreate();
	assert(createdCond.name == "gate1");
	auto gate = cast(Gate1D) createdCond.gate;
	assert(gate.data.min == 1.0 && gate.data.max == 9.0);

	// simulate the user dragging the gate's edges in the GUI, then
	// check elderCondition1dGetBounds() (what elder.engine's own
	// fillHistogramsAndSyncConditions() calls every processor pass)
	// reads the NEW values back, not the ones it was created with
	gate.data.min = 2.0;
	gate.data.max = 8.0;
	double left, right;
	elderCondition1dGetBounds(cond, &left, &right);
	assert(left == 2.0 && right == 8.0);

	// an out-of-range handle must be a no-op, not a crash
	elderCondition1dGetBounds(9999, &left, &right);
	assert(left == 2.0 && right == 8.0); // untouched

	// same again for the Window2D quarter - Gate2D's own xmin/xmax/
	// ymin/ymax map onto elder's own left/right/bottom/top directly
	int cond2d = elderCondition2dCreate("gate2d1\0".ptr, h2d, 1.0, 9.0, 2.0, 8.0);
	auto createdCond2d = receiveOnly!MsgCondition2DCreate();
	assert(createdCond2d.name == "gate2d1");
	auto gate2d = cast(Gate2D) createdCond2d.gate;
	assert(gate2d.data.xmin == 1.0 && gate2d.data.xmax == 9.0 && gate2d.data.ymin == 2.0 && gate2d.data.ymax == 8.0);

	gate2d.data.xmin = 3.0;
	gate2d.data.xmax = 7.0;
	gate2d.data.ymin = 4.0;
	gate2d.data.ymax = 6.0;
	double left2d, right2d, bottom2d, top2d;
	elderCondition2dGetBounds(cond2d, &left2d, &right2d, &bottom2d, &top2d);
	assert(left2d == 3.0 && right2d == 7.0 && bottom2d == 4.0 && top2d == 6.0);

	elderCondition2dGetBounds(9999, &left2d, &right2d, &bottom2d, &top2d);
	assert(left2d == 3.0 && right2d == 7.0 && bottom2d == 4.0 && top2d == 6.0); // untouched

	// same again for the Polygon2D quarter - PolyGate's own
	// data.points (a variable-length double[2][]) instead of a fixed
	// handful of doubles, including the grow/shrink round trip fairy's
	// own real PolyGate.add_or_remove_point() lets a user do
	// interactively (see elderConditionPolygonCreate()'s own doc
	// comment in this module for why that needs its own dedicated
	// "ask the count, then fill a buffer that size" pair, not a fixed
	// 4-double signature like the Window2D one above).
	double[] triangle = [0.0, 0.0, 0.0, 1.0, 1.0, 0.0];
	int condPoly = elderConditionPolygonCreate("polygate1\0".ptr, h2d, 3, triangle.ptr);
	auto createdPoly = receiveOnly!MsgConditionPolygonCreate();
	assert(createdPoly.name == "polygate1");
	auto polyGate = cast(PolyGate) createdPoly.gate;
	assert(polyGate.data.points == [[0.0, 0.0], [0.0, 1.0], [1.0, 0.0]]);

	assert(elderConditionPolygonPointCount(condPoly) == 3);
	double[6] outTriangle;
	elderConditionPolygonGetBounds(condPoly, outTriangle.ptr);
	assert(outTriangle == [0.0, 0.0, 0.0, 1.0, 1.0, 0.0]);

	// simulate the user inserting a vertex via the real GUI (PolyGate's
	// own add_or_remove_point()) - grow from 3 to 4 points
	polyGate.data.points = [[0.0, 0.0], [0.0, 10.0], [10.0, 10.0], [10.0, 0.0]];
	assert(elderConditionPolygonPointCount(condPoly) == 4, "expected the point count to reflect the grow immediately");
	double[8] outSquare;
	elderConditionPolygonGetBounds(condPoly, outSquare.ptr);
	assert(outSquare == [0.0, 0.0, 0.0, 10.0, 10.0, 10.0, 10.0, 0.0]);

	// simulate removing a vertex - shrink back to 3
	polyGate.data.points = [[0.0, 0.0], [0.0, 1.0], [1.0, 0.0]];
	assert(elderConditionPolygonPointCount(condPoly) == 3, "expected the point count to reflect the shrink immediately");
	double[6] outTriangleAgain;
	elderConditionPolygonGetBounds(condPoly, outTriangleAgain.ptr);
	assert(outTriangleAgain == [0.0, 0.0, 0.0, 1.0, 1.0, 0.0]);

	// an out-of-range handle must be a no-op (point count: -1,
	// "unknown" - matching VizConnector.conditionPolygonPointCount's
	// own documented sentinel), not a crash
	assert(elderConditionPolygonPointCount(9999) == -1);

	// the Threshold quarter - realized as an ordinary value.Value
	// marker, not a dedicated Gate class (this module's own doc
	// comment on elder_conditions_threshold has the full "why").
	// edge=1.0 ("rising") at creation must produce the "rising" text label.
	int condThresh = elderConditionThresholdCreate("threshgate1\0".ptr, h2d, 0.5, 1.0);
	auto createdThresh = receiveOnly!MsgConditionThresholdCreate();
	assert(createdThresh.name == "threshgate1");
	auto threshVal = cast(ValueMarker) createdThresh.val;
	assert(threshVal.data.value == 0.5 && threshVal.data.dimension == 1,
		"expected a Threshold condition's Value to default to the y-axis (dimension 1), per the project discussion");
	assert(threshVal.data.text == "rising");

	// simulate the user dragging the line - elderConditionThresholdGetBounds()
	// (what elder.engine's own fillHistogramsAndSyncConditions() calls
	// every processor pass) must read the NEW level back, with edge
	// unchanged ("rising" -> 1.0)
	threshVal.data.value = 0.75;
	double level, edge;
	elderConditionThresholdGetBounds(condThresh, &level, &edge);
	assert(level == 0.75 && edge == 1.0);

	// simulate the user editing the text label (the properties
	// window's own generic string-field widget - no dedicated edge
	// widget exists) to "falling", including surrounding whitespace
	// and mixed case, both of which parseEdgeText() must tolerate
	threshVal.data.text = "  Falling  ";
	elderConditionThresholdGetBounds(condThresh, &level, &edge);
	assert(level == 0.75 && edge == -1.0, "expected \"  Falling  \" to parse as edge=falling (-1.0)");

	// and to "rising or falling" (the third of elder's own three edge
	// kinds - edge=0.0)
	threshVal.data.text = "Rising Or Falling";
	elderConditionThresholdGetBounds(condThresh, &level, &edge);
	assert(edge == 0.0, "expected \"Rising Or Falling\" to parse as edge=rising-or-falling (0.0)");

	// any text that ISN'T exactly one of the three recognized labels
	// (once trimmed/case-folded) must fall back to 1.0 ("rising") -
	// matching elder's own numeric default edge (processor.cpp's own
	// defaultConditionValues(), {0.5, 1.0})
	threshVal.data.text = "something else entirely";
	elderConditionThresholdGetBounds(condThresh, &level, &edge);
	assert(edge == 1.0, "expected any unrecognized text to fall back to edge=rising");

	// an out-of-range handle must be a no-op, not a crash
	level = -1.0; edge = -1.0;
	elderConditionThresholdGetBounds(9999, &level, &edge);
	assert(level == -1.0 && edge == -1.0); // untouched
}
