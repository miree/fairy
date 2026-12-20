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

module histogram;
@safe:

import item;
import std.json;
import serializeJSON;



class Hist1Factory : ItemFactory {
	override Item create(ref JSONValue json) {
		import std.stdio;
		return new Hist1(json);
	}
}



interface Hist1Export {
	void export_to_file(string filename, int rebin);
}
void export_hist1_to_file(double[] bins, double left, double right, string filename, int rebin) {
	import std.stdio;
	double bin_width = rebin*(right-left)/bins.length;
	auto f = File(filename,"w+");
	double bin = 0;
	int count = rebin;
	foreach(i,w;bins) {
		--count;
		if (w !is double.init) bin += w;
		if (count == 0 ) {
			double x = 0.5*bin_width + left + (i/rebin)*(right-left)/(bins.length/rebin);
			f.writeln(x, " ", bin);
			count = rebin;
			bin = 0;
		}
	}
}	


interface Hist1Stats {
	bool get_stats(out double mean, out double stddev, out double counts, double left, double right);
}
bool get_stats_hist1(const(double[]) bins, double h_left, double h_right, double left, double right, out double mean, out double stddev, out double counts) {
	real sum_w = 0;
	real sum_wx = 0;
	real sum_wx2 = 0;
	assert (left !is double.init);
	assert (right !is double.init);
	if (left > right) {
		import std.algorithm;
		swap(left,right);
	}
	double bin_width = (h_right-h_left)/bins.length;
	foreach(i,w;bins) {
		if (w is double.init) continue;
		//double x = 0.5*bin_width + h_left + i*(h_right-h_left)/bins.length;
		real x = h_left + i*(h_right-h_left)/bins.length;
		real x2 = x*x;
		if (x >= left && x < right) {
			//sum_w += w;
			//sum_wx += w*x;
			//sum_wx2 += w*x2;
			sum_w += w*bin_width;
			sum_wx += w*(bin_width*x+0.5*bin_width*bin_width);
			sum_wx2 += w*(bin_width*x2+bin_width*bin_width*x+bin_width*bin_width*bin_width/3.0);
		}
	}
	if (sum_w == 0) return false;
	import std.math;
	mean = sum_wx / sum_w;
	stddev = sqrt(sum_wx2/sum_w - mean*mean);
	counts = sum_w/bin_width;
	return true;
}



import graphics;

class Hist1 : Visual, Hist1Export, FitDataSource, Item, HasProperties
{
public:
	struct Data{
		@SERIALIZE double[] bins;
		@SERIALIZE string bins_base64;
		@SERIALIZE @EDITABLE double left;
		@SERIALIZE @EDITABLE double right;
		@SERIALIZE @EDITABLE string xlabel;
		@SERIALIZE double overflow;
		@SERIALIZE double underflow;
		@SERIALIZE bool   zero_init; // if true, histogram is initialized with 0 insteas of NaN
	}
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }
	this(ulong length, double left, double right, string xlabel, bool zero = false) { 
		data.bins = new double[length];
		backbuffer = new double[length];
		if (zero) data.bins[] = 0.0;
		if (zero) backbuffer[] = 0.0;
		data.left = left;
		data.right = right;
		data.xlabel = xlabel;
		data.underflow = 0.0;
		data.overflow = 0.0;
		data.zero_init = zero;
		if (data.left is double.init) {
			data.left = 0.0;
		} 
		if (data.right is double.init) {
			data.right = data.bins.length;
		}
	}
	// constructs a histogram pre-populated with existing bin content -- used by
	// ui.import_histogram() to snapshot-import a file's data once, as opposed to
	// FileHistogram, which keeps a live reference to the file and re-reads it.
	this(double[] bins, double left, double right, string xlabel) {
		data.bins = bins;
		backbuffer = new double[bins.length];
		data.left = left;
		data.right = right;
		data.xlabel = xlabel;
		data.underflow = 0.0;
		data.overflow = 0.0;
		data.zero_init = false;
	}
	@trusted
	this(ref JSONValue json) {
		import std.stdio;
		import std.base64;
		import std.zlib;
		try{
			data = deserialize!Data(json);
			if (data.bins_base64.length > 0) {
				data.bins = cast(double[])std.zlib.uncompress(Base64.decode(data.bins_base64));
				data.bins_base64.length = 0;
			}
		} catch(Exception e) {
			writeln("XXX ", e.msg);
		} 
	}
	@trusted
	override JSONValue toJSON() {
		import std.base64;
		import std.zlib;
		data.bins_base64 = Base64.encode(std.zlib.compress(cast(ubyte[])data.bins));
		auto tmp = data.bins;
		data.bins.length = 0;
		auto result = serialize(data);
		data.bins = tmp; 
		return result;
	}
	override string get_type()  {
		return "histogram.Hist1";
	}
	override void reset() {
		if (data.zero_init) data.bins[] = 0.0;
		else                data.bins[] = double.init;
		++item_version;
	}


	void write_stats(double left, double right) {
		double sum_w = 0;
		double sum_wx = 0;
		double sum_wx2 = 0;
		if (left is double.init) left = data.left;
		if (right is double.init) right = data.right;
		double bin_width = (data.right-data.left)/data.bins.length;
		foreach(i,w;data.bins) {
			if (w is double.init) continue;
			double x = 0.5*bin_width + data.left + i*(data.right-data.left)/data.bins.length;
			double x2 = x*x;
			if (x >= left && x < right) {
				sum_w += w;
				sum_wx += w*x;
				sum_wx2 += w*x2;
			}
		}
		import std.math;
		double mu = sum_wx / sum_w;
		double sigma = sqrt(sum_wx2/sum_w - mu*mu);
		import std.stdio;
		writeln("mu = ", mu, "   sigma = ", sigma);
	}

	void export_to_file(string filename, int rebin) {
		export_hist1_to_file(data.bins, data.left, data.right, filename, rebin);
	}

	void fill(double position, double value = 1.0, bool expand = false) @nogc {
		++item_version;
		import std.math;
		long idx = cast(long)floor(1.0*data.bins.length*(position - data.left)/(data.right-data.left));
		//import std.stdio; writeln("fill pos ", idx);
		if (expand) {
			//import std.stdio;
			//writeln("histogram is filled in expand mode");
			if (idx < 0) {
				//writeln("underflow => need to expand left = ", data.left, " right = ", data.right);
				data.left -= (data.right-data.left); // double the size
				//writeln("             expanded       left = ", data.left, " right = ", data.right);
				for(uint i = 0; i < data.bins.length; ++i) {
					long nfrom = cast(long)data.bins.length-(i  +1);
					long nto   = cast(long)data.bins.length-(i/2+1);
					if (i%2 == 0) { // even "from" index
						data.bins[nto] = data.bins[nfrom];
					} else { // odd "from" index
						     if (data.bins[nto]    is double.init) data.bins[nto]  = data.bins[nfrom];
						else if (data.bins[nfrom] !is double.init) data.bins[nto] += data.bins[nfrom];
					}
				}
				for(uint i = 0; i < data.bins.length/2; ++i) {
					data.bins[i] = data.zero_init?0.0:double.init;
				}
				fill(position,value,expand);
				return;
			} else if (idx >= data.bins.length) {
				//writeln("overflow => need to expand left = ", data.left, " right = ", data.right);
				data.right += (data.right-data.left); // double the size
				//writeln("                  expanded left = ", data.left, " right = ", data.right);
				for(uint i = 0; i < data.bins.length; ++i) {
					uint nfrom = i;
					uint nto   = i/2;
					if (i%2 == 0) { // even "from" index
						data.bins[nto] = data.bins[nfrom];
					} else { // odd "from" index
						     if (data.bins[nto]    is double.init) data.bins[nto]  = data.bins[nfrom];
						else if (data.bins[nfrom] !is double.init) data.bins[nto] += data.bins[nfrom];
					}
				}
				import std.stdio;
				for(uint i = 0; i < data.bins.length/2; ++i) {
					data.bins[data.bins.length-(i+1)] = data.zero_init?0.0:double.init;
				}
				fill(position,value,expand);
				return;
			} 
		} 

		     if (idx < 0)                 data.underflow += value;
		else if (idx >= data.bins.length) data.overflow  += value;
		else {
			if (data.bins[cast(ulong)idx] is double.init) {
				data.bins[cast(ulong)idx] = value;
			} else {
				data.bins[cast(ulong)idx] += value;
			} 
		}
	}

	void set_bin(int bin, double value) {
		if (bin >= 0 && bin < data.bins.length) {
			++item_version;
			//data.bins[bin] = value;
			backbuffer[bin] = value;
			if (bin == data.bins.length-1) {
				import std.algorithm;
				swap(data.bins, backbuffer);
			}
		}
	}

	// Wholesale replace of bins/left/right - elder's own auto-ranging
	// (elder.growable_hist1d.GrowableHist1D) calls this on an actual
	// range expansion, after it has already rebinned its own copy of
	// the data (the same "merge adjacent bin pairs, zero the newly
	// grown half" in-place reshuffle this very fill(expand=true) does
	// below - just done by elder itself now, once, so every viz tool
	// gets expanding histograms "for free" rather than reimplementing
	// this same buffering/expansion logic). An ordinary fill() still
	// goes through the normal per-event path below; this is only for
	// the rare "the range itself just changed" moment.
	void setBins(double[] bins, double left, double right) {
		data.bins = bins;
		data.left = left;
		data.right = right;
		++item_version;
	}

	override ulong getVersion() {
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}

	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null) 
	{
		return new Hist1Visualizer(old, item_version, data.bins, data.xlabel, data.left, data.right);
	}

	override double get_bin_width() {
		double bin_width = (data.right-data.left)/data.bins.length;
		return bin_width;
	}
	override double[3][] get_data(double[2] region) {
		double left=region[0];
		double right=region[1];
		double bin_width = (data.right-data.left)/data.bins.length;
		double[3][] result;
		foreach(idx, y; data.bins) {
			double x = data.left+idx*(data.right-data.left)/data.bins.length;
			x += bin_width/2;
			if (x >= left && x < right && y) {
				import std.math;
				double[3] dp = [x,(y is double.init)?0:y,y>1?sqrt(y):1];
				result ~= dp;
			}
		}
		return result;
	}

private:
	Data data;
	double[] backbuffer;
	ulong item_version = 0;
}


//////////////////////////////////////////////////////////////////////////////////////////////
// Hist1MinusFunction: the difference of a Hist1 and a fitted Function, evaluated at each bin --
// e.g. a histogram with the fit to its background (on either side of an odd-shaped peak, say)
// subtracted off, leaving just the peak. Error bars are (for now) simply sqrt(bincontent) of the
// source histogram -- not yet accounting for the fitted function's own (correlated, since all
// its evaluated points share the same fit parameters) error contribution.
//////////////////////////////////////////////////////////////////////////////////////////////

// Reconstructs a dense bin grid (values[idx]/errors[idx], both double.init where the source
// didn't report a point -- e.g. a Hist1 bin that is exactly 0) from a generic FitDataSource's
// get_bin_width() and every point its get_data() returns, so a caller can work with a source's
// bins without needing a concrete histogram type. Also returns the reconstructed left/right (bin
// edges) and bin_width. Shared by Hist1MinusFunction and Hist1Integral.
private void reconstruct_dense_bins(FitDataSource source, out double[] values, out double[] errors,
                                     out double left, out double right, out double bin_width) {
	import std.algorithm, std.math;
	bin_width = source.get_bin_width();
	if (bin_width is double.init || bin_width <= 0) throw new Exception("source has no usable bin width");

	auto points = source.get_data([-double.max, double.max]);
	if (points.length == 0) {
		values.length = 0;
		errors.length = 0;
		left = 0; right = 0;
		return;
	}

	double min_x = points[0][0], max_x = points[0][0];
	foreach(p; points) {
		min_x = min(min_x, p[0]);
		max_x = max(max_x, p[0]);
	}
	left  = min_x - bin_width/2;
	right = max_x + bin_width/2;
	ulong n = max(1, cast(long)round((right-left)/bin_width));

	values.length = n;
	errors.length = n;
	values[] = double.init;
	errors[] = double.init;
	foreach(p; points) {
		double x = p[0], y = p[1], err = p[2];
		long idx = cast(long)round((x-left)/bin_width - 0.5);
		if (idx < 0 || idx >= cast(long)n) continue;
		values[cast(ulong)idx] = y;
		errors[cast(ulong)idx] = err;
	}
}

class Hist1MinusFunctionFactory : ItemFactory {
	override Item create(ref JSONValue json) {
		return new Hist1MinusFunction(json);
	}
}

import functions;
class Hist1MinusFunction : Visual, Hist1Export, FitDataSource, Item, HasProperties {
	struct Data {
		// field name kept for session-file compatibility with the first version of this item,
		// which only accepted a concrete Hist1 -- any FitDataSource is accepted now (Hist1,
		// Hist2Projection, Hist2ProjectionBg, FileHistogram, ...).
		@SERIALIZE @EDITABLE string hist1name;
		@SERIALIZE @EDITABLE string functionname;
	}
	Data data;
	string xlabel = ""; // FitDataSource carries no axis label, so this stays empty for now
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }

	this(string hist1name, string functionname) {
		data.hist1name = hist1name;
		data.functionname = functionname;
	}
	this(ref JSONValue json) {
		data = deserialize!Data(json);
	}

	void export_to_file(string filename, int rebin) {
		do_subtract();
		export_hist1_to_file(bins, left, right, filename, rebin);
	}

	// Item interface
	override JSONValue toJSON() { return serialize(data); }
	override string get_type()  { return "histogram.Hist1MinusFunction"; }
	override void reset() {}
	override ulong getVersion() {
		import fairy, std.stdio;
		auto h1_ptr = data.hist1name in session.items;
		auto fn_ptr = data.functionname in session.items;
		if (h1_ptr is null || fn_ptr is null) {
			writeln("Hist1MinusFunction: source or function is missing");
			return item_version;
		}
		auto test_source_item = cast(Visual)h1_ptr.item;
		auto test_source      = cast(FitDataSource)h1_ptr.item;
		auto test_func        = cast(Function)fn_ptr.item;
		if (test_source_item is null || test_source is null || test_func is null) return item_version;
		source_item = test_source_item;
		source      = test_source;
		func        = test_func;

		if (source_version == -1 || source_item.getVersion() > source_version ||
		    func_version   == -1 || func.getVersion()        > func_version) {
			source_version = source_item.getVersion();
			func_version   = func.getVersion();
			++item_version;
			dirty = true;
		}
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}

	// Visual interface
	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null) {
		if (old !is null && !dirty) return old;
		try {
			do_subtract();
		} catch (Exception e) {
			import std.stdio;
			writeln("cannot create visualizer for ", data.hist1name, " minus ", data.functionname, ": ", e.msg);
			dirty = false;
			return null;
		}
		dirty = false;
		return new Hist1ErrorBarVisualizer(null, item_version, bins, bin_errors, xlabel, left, right);
	}

	// FitDataSource interface
	override double get_bin_width() {
		return (right-left)/bins.length;
	}
	override double[3][] get_data(double[2] region) {
		do_subtract();
		double bin_width = (right-left)/bins.length;
		double[3][] result;
		foreach(idx, y; bins) {
			double x = left+idx*(right-left)/bins.length;
			x += bin_width/2;
			if (x >= region[0] && x < region[1]) {
				double err = (bin_errors[idx] > 1.0) ? bin_errors[idx] : 1.0;
				double[3] dp = [x, y, err];
				result ~= dp;
			}
		}
		return result;
	}

	// Rebuilds bins/bin_errors over the source's full range by asking it (via the generic
	// FitDataSource interface, not any concrete type) for every point it has, then reconstructing
	// a dense bin grid from get_bin_width() and the min/max x actually returned -- this is what
	// lets this item work on anything implementing FitDataSource (Hist1, Hist2Projection,
	// Hist2ProjectionBg, FileHistogram, ...), not just a concrete Hist1. A position the source
	// didn't return a point for (e.g. Hist1.get_data() skips bins with a value of exactly 0)
	// stays double.init -- the same "no data here" convention Hist1Visualizer already draws as a
	// gap, rather than silently treating "not returned" as "zero".
	//
	// Error bars are, for now, simply whatever the source's own get_data() already reports as
	// each point's error (sqrt(bincontent) for a plain Hist1/Hist2Projection) -- the function's
	// own (correlated, since every evaluated point shares the same fit parameters) error
	// contribution isn't accounted for yet.
	void do_subtract() {
		import fairy;
		auto h1_ptr = data.hist1name in session.items;
		if (h1_ptr is null) throw new Exception("Hist1MinusFunction fails: no item (source) with name " ~ data.hist1name);
		auto fn_ptr = data.functionname in session.items;
		if (fn_ptr is null) throw new Exception("Hist1MinusFunction fails: no item (function) with name " ~ data.functionname);

		source_item = cast(Visual)h1_ptr.item;
		source      = cast(FitDataSource)h1_ptr.item;
		func        = cast(Function)fn_ptr.item;
		if (source_item is null || source is null) throw new Exception("Hist1MinusFunction fails: " ~ data.hist1name ~ " is not a fittable (FitDataSource) item");
		if (func is null) throw new Exception("Hist1MinusFunction fails: " ~ data.functionname ~ " is not a Function");

		double bin_width;
		double[] values, errors;
		reconstruct_dense_bins(source, values, errors, left, right, bin_width);

		bins.length = values.length;
		bin_errors.length = values.length;
		foreach(i, v; values) {
			if (v is double.init) { bins[i] = double.init; bin_errors[i] = double.init; continue; }
			double x = left + (i+0.5)*bin_width;
			bins[i]       = v - func.evaluate(x);
			bin_errors[i] = errors[i];
		}
	}

private:
	ulong item_version = 0;
	long source_version = -1;
	long func_version = -1;

	bool dirty = true;
	double[] bins;
	double[] bin_errors;
	double left, right;

	Visual source_item;
	FitDataSource source;
	Function func;
}


//////////////////////////////////////////////////////////////////////////////////////////////
// Hist1Integral: fits a Function to one or more background 1D-gates (reusing the same
// overlap-merge rules as Hist2ProjectionBg: overlapping backgrounds are merged, and where a
// background overlaps the peak gate the peak wins, shrinking the background), then integrates
// (sum of bins minus the fitted function, ignoring bins the source never reported a point for)
// over the peak 1D-gate. Works on any FitDataSource, same as Hist1MinusFunction.
//
// Deliberately NOT a Visual -- for now this just exposes a scalar result (read via the
// properties window, or the hist1integral/hist1integral_value console commands); a canvas-drawn
// result (e.g. a text label near the peak, as FunctionVisualizer already does for chi^2/ndf) may
// be added later.
//
// The fit mode (chi-square vs log-likelihood) follows the Function's own loglikelihood flag, so
// there is no separate flag to manage here. Error is, for now, sqrt(sum of the peak region's raw
// bin values) -- independent-Poisson error on the sum, same simplification as Hist1MinusFunction,
// still not accounting for the fitted function's own (correlated) error contribution.
//////////////////////////////////////////////////////////////////////////////////////////////

class Hist1IntegralFactory : ItemFactory {
	override Item create(ref JSONValue json) {
		return new Hist1Integral(json);
	}
}

import gate;
class Hist1Integral : Visual, Item, HasProperties {
	struct Data {
		@SERIALIZE @EDITABLE string sourcename;
		@SERIALIZE @EDITABLE string functionname;
		@SERIALIZE @EDITABLE string peak_gatename;
		@SERIALIZE          string[] bg_gatenames; // not @EDITABLE: array fields aren't supported by the generic properties editor

		// computed output, not user input -- @SERIALIZE only, so it's still visible (read-only)
		// in the generic properties window and persists across session save/load.
		@SERIALIZE double integral;
		@SERIALIZE double integral_error;
	}
	Data data;
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }

	this(string sourcename, string functionname, string peak_gatename, string[] bg_gatenames) {
		data.sourcename    = sourcename;
		data.functionname  = functionname;
		data.peak_gatename = peak_gatename;
		data.bg_gatenames  = bg_gatenames.dup;
	}
	this(ref JSONValue json) {
		data = deserialize!Data(json);
	}

	// Item interface
	override JSONValue toJSON() { return serialize(data); }
	override string get_type()  { return "histogram.Hist1Integral"; }
	override void reset() {}

	// Visual interface -- draws nothing itself beyond text (see Hist1IntegralVisualizer below);
	// getVersion() is what keeps the displayed result live as the source/function/gates change.
	override ulong getVersion() {
		update();
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}
	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null) {
		if (old !is null && !dirty) return old;
		dirty = false;
		return new Hist1IntegralVisualizer(old, item_version, this);
	}

	// Recomputes (fit + integral) only if the source, function, or any gate actually changed
	// since the last call -- a GSL fit is far more expensive than the prefix-sum math the other
	// projection/subtraction items use, so this is deliberately not redone on every call.
	void update() {
		import fairy, std.stdio;
		auto src_ptr  = data.sourcename in session.items;
		auto fn_ptr   = data.functionname in session.items;
		auto peak_ptr = data.peak_gatename in session.items;
		if (src_ptr is null || fn_ptr is null || peak_ptr is null) {
			writeln("Hist1Integral: source, function, or peak gate is missing");
			return;
		}
		auto test_source_item = cast(Visual)src_ptr.item;
		auto test_func        = cast(Function)fn_ptr.item;
		auto test_peak        = cast(Gate1D)peak_ptr.item;
		if (test_source_item is null || test_func is null || test_peak is null) return;

		Gate1D[] test_bg_gates;
		test_bg_gates.length = data.bg_gatenames.length;
		foreach(i, name; data.bg_gatenames) {
			auto ptr = name in session.items;
			test_bg_gates[i] = (ptr !is null) ? cast(Gate1D)ptr.item : null;
		}

		bool changed = (source_version == -1) || (test_source_item.getVersion() > source_version)
		            || (func_version   == -1) || (test_func.getVersion()        > func_version);

		double new_peak_min = test_peak.data.min + test_peak.min_delta;
		double new_peak_max = test_peak.data.max + test_peak.max_delta;
		if (new_peak_min !is peak_min_cached || new_peak_max !is peak_max_cached) changed = true;

		if (bg_min_cached.length != test_bg_gates.length) {
			bg_min_cached.length = test_bg_gates.length;
			bg_max_cached.length = test_bg_gates.length;
			changed = true;
		}
		foreach(i, g; test_bg_gates) {
			double bmin = (g !is null) ? g.data.min+g.min_delta : double.init;
			double bmax = (g !is null) ? g.data.max+g.max_delta : double.init;
			if (bmin !is bg_min_cached[i] || bmax !is bg_max_cached[i]) changed = true;
			bg_min_cached[i] = bmin;
			bg_max_cached[i] = bmax;
		}
		peak_min_cached = new_peak_min;
		peak_max_cached = new_peak_max;

		if (!changed) return;

		try {
			do_integrate();
		} catch (Exception e) {
			writeln("cannot compute integral for ", data.sourcename, ": ", e.msg);
			return;
		}
		source_version = test_source_item.getVersion();
		func_version   = test_func.getVersion();
		++item_version;
		dirty = true;
	}

	// recomputes unconditionally -- update() is the normal entry point; this is for export/
	// console commands that want to force a fresh computation and surface any failure directly.
	void do_integrate() {
		import fairy, std.math, std.algorithm;
		auto src_ptr = data.sourcename in session.items;
		if (src_ptr is null) throw new Exception("Hist1Integral fails: no item (source) with name " ~ data.sourcename);
		auto fn_ptr = data.functionname in session.items;
		if (fn_ptr is null) throw new Exception("Hist1Integral fails: no item (function) with name " ~ data.functionname);
		auto peak_ptr = data.peak_gatename in session.items;
		if (peak_ptr is null) throw new Exception("Hist1Integral fails: no item (peak gate) with name " ~ data.peak_gatename);

		auto source_item = cast(Visual)src_ptr.item;
		auto source      = cast(FitDataSource)src_ptr.item;
		auto func        = cast(Function)fn_ptr.item;
		auto peak_gate   = cast(Gate1D)peak_ptr.item;
		if (source_item is null || source is null) throw new Exception("Hist1Integral fails: " ~ data.sourcename ~ " is not a fittable (FitDataSource) item");
		if (func is null) throw new Exception("Hist1Integral fails: " ~ data.functionname ~ " is not a Function");
		if (peak_gate is null) throw new Exception("Hist1Integral fails: " ~ data.peak_gatename ~ " is not a Gate1D");
		this.peak_gate = peak_gate; // kept around for Hist1IntegralVisualizer to read the peak's current position

		Gate1D[] bg_gates;
		bg_gates.length = data.bg_gatenames.length;
		foreach(i, name; data.bg_gatenames) {
			auto ptr = name in session.items;
			auto g = (ptr !is null) ? cast(Gate1D)ptr.item : null;
			if (g !is null && g.data.direction != peak_gate.data.direction) {
				throw new Exception("Hist1Integral fails: background gate \"" ~ name ~ "\" has a different direction than the peak gate \"" ~ data.peak_gatename ~ "\"");
			}
			bg_gates[i] = g;
		}

		double bin_width, left, right;
		double[] values, errors;
		reconstruct_dense_bins(source, values, errors, left, right, bin_width);
		ulong n = values.length;
		if (n == 0) {
			data.integral = 0;
			data.integral_error = 0;
			return;
		}

		double peak_min = peak_gate.data.min + peak_gate.min_delta;
		double peak_max = peak_gate.data.max + peak_gate.max_delta;
		auto peak_range = gate_bin_range(peak_min, peak_max, left, right, n);

		ProjBinRange[] bg_ranges;
		foreach(g; bg_gates) {
			if (g is null) continue; // missing/renamed background gate -- treat as nonexistent
			double bmin = g.data.min + g.min_delta;
			double bmax = g.data.max + g.max_delta;
			auto r = gate_bin_range(bmin, bmax, left, right, n);
			if (r.lo <= r.hi) bg_ranges ~= r;
		}
		// auto bg_final = subtract_bin_range(merge_bin_ranges(bg_ranges), peak_range);

		// fit the function to the background region(s) only, converting the (post-merge,
		// post-overlap-subtraction) bin ranges back into world-coordinate regions
		double[2][] fit_regions;
		foreach(r; bg_ranges) fit_regions ~= [left + r.lo*bin_width, left + (r.hi+1)*bin_width];
		if (fit_regions.length > 0) {
			if (func.use_loglikelihood) func.fit_loglikelihood(source, fit_regions, false, true, false, 250);
			else                         func.fit(source, fit_regions, false, true, false, 250);
		}

		double integral = 0;
		double variance  = 0;
		if (peak_range.lo <= peak_range.hi) {
			foreach(idx; peak_range.lo .. peak_range.hi+1) {
				if (idx < 0 || idx >= cast(long)n) continue;
				double v = values[cast(ulong)idx];
				if (v is double.init) continue;
				double x = left + (idx+0.5)*bin_width;
				integral += v - func.evaluate(x);
				variance += v;
			}
		}
		data.integral       = integral;
		data.integral_error = sqrt(variance > 0 ? variance : 0.0);
	}

	// returns a short human-readable summary, recomputing first if anything changed
	string value_string() {
		update();
		return format_result();
	}

	// formats the already-computed result without recomputing anything -- const, so it's safe
	// to call from Hist1IntegralVisualizer.draw() (which, like every other Visualizer's draw(),
	// must not mutate the item: getVersion() is what keeps the result up to date before draw()
	// ever runs).
	string format_result() const {
		import std.format;
		return format("integral = %g +- %g [%0.3g%%]", data.integral, data.integral_error, 100.0*data.integral_error/data.integral);
	}

private:
	ulong item_version = 0;
	long source_version = -1;
	long func_version = -1;
	bool dirty = true;

	double peak_min_cached = double.init, peak_max_cached = double.init;
	double[] bg_min_cached, bg_max_cached;

	Gate1D peak_gate;
}

// Draws Hist1Integral's result as text centered horizontally on the peak gate's current
// position, near the top of the canvas's currently visible y-range (deliberately not placed at
// the data's own height, to avoid any dependency on the source's value range or autoscaling).
// Pure annotation -- dim=0 and get_leftright()/get_bottomtop_in_leftright() both return false,
// so this never influences autoscaling, same as a Gate1D's own visualizer.
class Hist1IntegralVisualizer : Visualizer {
public:
	this(Visualizer old, ulong itemversion, Hist1Integral integ) {
		ulong dim;
		super(itemversion, dim=0);
		this.integ = integ;
	}

	override string getXlabel() { return ""; }
	override string getYlabel() { return ""; }
	override double getValue(double x, double y) { return double.init; }
	override bool get_leftright(out double[2] lr, in Transform[3] t, bool zoom = false) { return false; }
	override bool get_bottomtop_in_leftright(out double[2] bt, in double[2] lr, in Transform[3] t, bool zoom = false) { return false; }

	import graphics, transform;
	@trusted override void draw(BackendInterface d, in Transform[3] t, bool modified) const {
		if (integ.peak_gate is null) return;
		try {
			double peak_min = integ.peak_gate.data.min + integ.peak_gate.min_delta;
			double peak_max = integ.peak_gate.data.max + integ.peak_gate.max_delta;
			double center_x = 0.5*(peak_min+peak_max);
			string text = integ.format_result();

			double cx = t[0].world2canvas(t[0].log(center_x));
			double cy = t[1].world2canvas(0.5*(t[1].max+t[1].min));
			double width, height;
			d.text_extent(text, width, height);
			double x_text = cx-width/2;
			double y_text = cy+height*1.2;
			d.set_color(0.9,0.9,0.9);
			d.text(x_text-1, y_text-1, text);
			d.text(x_text-1, y_text+1, text);
			d.text(x_text+1, y_text-1, text);
			d.text(x_text+1, y_text+1, text);
			d.stroke();
			d.set_color(0,0,0);
			d.text(x_text, y_text, text);
			d.stroke();
		} catch (Exception e) {
			import std.stdio;
			writeln("there was an Exception: ", e.file, ":", e.line, " -> ", e.msg, "\r");
		}
	}

private:
	Hist1Integral integ;
}


class Hist2Factory : ItemFactory {
	override Item create(ref JSONValue json) {
		import std.stdio;
		return new Hist2(json);
	}
}

interface Hist2Export {
	void export_to_file(string filename);
}
void export_hist2_to_file(double[] bins, ulong xbins, ulong ybins, string filename) {
	import std.stdio;
	auto f = File(filename,"w+");
	foreach(i,w;bins) {
		if (w is double.init) f.write(0, " ");
		else                  f.write(w, " ");
		if ((i+1)%xbins == 0) f.writeln;
	}
}	


class Hist2 : Visual, Item, Hist2Export, Hist2ProjectionSource, FitDataSource, HasProperties
{
public:
	struct Data{
		@SERIALIZE double initial;
		@SERIALIZE double[] bins;
		@SERIALIZE string bins_base64;
		@SERIALIZE ulong  bins_x;
		@SERIALIZE ulong  bins_y;
		@SERIALIZE @EDITABLE string xlabel;
		@SERIALIZE @EDITABLE double left;
		@SERIALIZE @EDITABLE double right;
		@SERIALIZE @EDITABLE string ylabel;
		@SERIALIZE @EDITABLE double bottom;
		@SERIALIZE @EDITABLE double top;
		@SERIALIZE double overflow;
		@SERIALIZE double underflow;
		@SERIALIZE double[9] quadrants;  // number of counts in the nine quadrants
		                                 // 0 1 2
		                                 // 3 4 5
		                                 // 6 7 8 
		                                 // counts[4] are inside the histogram
		                                 // counts[1] are above the histogram
		                                 // counts[5] are right outside
	}
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }
	this(ulong nbins_x, ulong nbins_y, double left, double right, string xlabel, double bottom, double top, string ylabel, double initial = double.init) {
		data.initial     = initial;
		data.bins        = new double[cast(uint)nbins_x*cast(uint)nbins_y];
		data.bins[]      = initial;
		data.bins_x      = nbins_x;
		data.bins_y      = nbins_y;
		data.xlabel      = xlabel;
		data.left        = left;
		data.right       = right;
		data.ylabel      = ylabel;
		data.bottom      = bottom;
		data.top         = top;	
		data.quadrants[] = initial;
		if (left is double.init && right is double.init && bottom is double.init && top is double.init) {
			data.left   = 0; data.right = nbins_x;
			data.bottom = 0; data.top   = nbins_y;
			return;
		}
		if (left is double.init || right is double.init || bottom is double.init || top is double.init) {
			throw new Exception("left,right,bottom,top must be specified all together or not at all");
		}
	}
	// constructs a histogram pre-populated with existing bin content -- used by
	// ui.import_histogram() to snapshot-import a file's data once, as opposed to
	// FileHistogram, which keeps a live reference to the file and re-reads it.
	this(double[] bins, ulong nbins_x, ulong nbins_y, double left, double right, string xlabel, double bottom, double top, string ylabel) {
		data.bins        = bins;
		data.bins_x      = nbins_x;
		data.bins_y      = nbins_y;
		data.xlabel      = xlabel;
		data.left        = left;
		data.right       = right;
		data.ylabel      = ylabel;
		data.bottom      = bottom;
		data.top         = top;
	}
	@trusted
	this(ref JSONValue json) {
		import std.stdio;
		import std.base64;
		import std.zlib;
		try{
			data = deserialize!Data(json);
			if (data.bins_base64.length > 0) {
				data.bins = cast(double[])std.zlib.uncompress(Base64.decode(data.bins_base64));
				data.bins_base64.length = 0;
			}
		} catch(Exception e) {
			writeln("exception in JSON-constructor of histogram.Hist2 ", e.msg);
		} 
	}
	@trusted
	override JSONValue toJSON()  
	{ 
		import std.base64;
		import std.zlib;
		data.bins_base64 = Base64.encode(std.zlib.compress(cast(ubyte[])data.bins));
		auto tmp = data.bins;
		data.bins.length = 0;
		auto result = serialize(data);
		data.bins = tmp; 
		return result; 
	}
	override string get_type()  {
		return "histogram.Hist2";
	}
	override void reset() {
		data.bins[] = data.initial;
		++item_version;
	}

	void export_to_file(string filename) {
		export_hist2_to_file(data.bins, data.bins_x, data.bins_y, filename);
	}

	void fill(double position_x, double position_y, double value = 1.0, bool expand = false) @nogc {
		++item_version;
		import std.math;
		long idx_x = cast(long)floor(1.0*data.bins_x*(position_x - data.left)  /(data.right - data.left  ));
		long idx_y = cast(long)floor(1.0*data.bins_y*(position_y - data.bottom)/(data.top   - data.bottom));
		import std.stdio;
		//writeln("fill2 ", idx_x, " ", idx_y);
		if (expand) {
			if (idx_x < 0) {
				//writeln("expand to left ", data.left);
				data.left -= (data.right-data.left); // double the size
				//writeln("expanded to left ", data.left);
				for(uint y = 0; y < data.bins_y; ++y) {
					for(uint x = 0; x < data.bins_x; ++x) {
						long xfrom = cast(long)data.bins_x-(x  +1);
						long xto   = cast(long)data.bins_x-(x/2+1);
						ulong ifrom = (y*data.bins_x+xfrom);
						ulong ito   = (y*data.bins_x+xto);
						if (x%2 == 0) { // even "from" index
							data.bins[ito] = data.bins[ifrom];
						} else { // odd "from" index
							     if (data.bins[ito]    is double.init) data.bins[ito]  = data.bins[ifrom];
							else if (data.bins[ifrom] !is double.init) data.bins[ito] += data.bins[ifrom];
						}
					}
					for(uint x = 0; x < data.bins_x/2; ++x) {
						data.bins[y*data.bins_x+x] = data.initial;
					}
				}
				fill(position_x,position_y,value,expand);
				return;
			} else if (idx_x >= data.bins_x) {
				data.right += (data.right-data.left); // double the size
				for(uint y = 0; y < data.bins_y; ++y) {
					for(uint x = 0; x < data.bins_x; ++x) {
						uint xfrom = x;
						uint xto   = x/2;
						ulong ifrom = (y*data.bins_x+xfrom);
						ulong ito   = (y*data.bins_x+xto);
						if (x%2 == 0) { // even "from" index
							data.bins[ito] = data.bins[ifrom];
						} else { // odd "from" index
							     if (data.bins[ito]    is double.init) data.bins[ito]  = data.bins[ifrom];
							else if (data.bins[ifrom] !is double.init) data.bins[ito] += data.bins[ifrom];
						}
					}
					for(uint x = 0; x < data.bins_x/2; ++x) {
						data.bins[y*data.bins_x+data.bins_x-(x+1)] = data.initial;
					}
				}
				fill(position_x,position_y,value,expand);
				return;
			} else if (idx_y < 0) {
				//writeln("expand to left ", data.left);
				data.bottom -= (data.top-data.bottom); // double the size
				//writeln("expanded to left ", data.left);
				for(uint y = 0; y < data.bins_y; ++y) {
					for(uint x = 0; x < data.bins_x; ++x) {
						long yfrom = cast(long)data.bins_y-(y  +1);
						long yto   = cast(long)data.bins_y-(y/2+1);
						ulong ifrom = (yfrom*data.bins_x+x);
						ulong ito   = (yto*data.bins_x+x);
						if (y%2 == 0) { // even "from" index
							data.bins[ito] = data.bins[ifrom];
						} else { // odd "from" index
							     if (data.bins[ito]    is double.init) data.bins[ito]  = data.bins[ifrom];
							else if (data.bins[ifrom] !is double.init) data.bins[ito] += data.bins[ifrom];
						}
					}
				}
				for(uint y = 0; y < data.bins_y/2; ++y) {
					for(uint x = 0; x < data.bins_x; ++x) {
						data.bins[y*data.bins_x+x] = data.initial;
					}
				}
				fill(position_x,position_y,value,expand);
				return;
			} else if (idx_y >= data.bins_y) {
				data.top += (data.top-data.bottom); // double the size
				for(uint y = 0; y < data.bins_y; ++y) {
					for(uint x = 0; x < data.bins_x; ++x) {
						uint yfrom = y;
						uint yto   = y/2;
						ulong ifrom = (yfrom*data.bins_x+x);
						ulong ito   = (yto*data.bins_x+x);
						if (y%2 == 0) { // even "from" index
							data.bins[ito] = data.bins[ifrom];
						} else { // odd "from" index
							     if (data.bins[ito]    is double.init) data.bins[ito]  = data.bins[ifrom];
							else if (data.bins[ifrom] !is double.init) data.bins[ito] += data.bins[ifrom];
						}
					}
				}
				for(uint y = 0; y < data.bins_y/2; ++y) {
					for(uint x = 0; x < data.bins_x; ++x) {
						data.bins[(data.bins_y-(y+1))*data.bins_x+x] = data.initial;
					}
				}
				fill(position_x,position_y,value,expand);
				return;
			}
		}

		//import std.stdio; writeln("fill at idx_x ", idx_x, ":", _lower, " ", _data[idx], " ", _higher);
		ulong quadrant = 0;
		if (idx_x >= 0) quadrant += (idx_x < data.bins_x)?1:2;
		if (idx_y >= 0) quadrant += (idx_y < data.bins_y)?3:6;

		if (data.quadrants[quadrant] is double.init) data.quadrants[quadrant] = value;
		else                                         data.quadrants[quadrant] += value;

		if (quadrant == 4) {
			ulong idx = (idx_y*data.bins_x+idx_x);
			if (data.bins[idx] is double.init) data.bins[idx] = value;
			else                               data.bins[idx] += value;
		}
	}
	void set_bin(int binx, int biny, double value) {
		if (binx >= 0 && binx < data.bins_x) {
			if (biny >= 0 && biny < data.bins_y) {
				++item_version;
				ulong idx = biny*data.bins_x+binx;
				data.bins[idx] = value;
			}
		}
	}

	// Wholesale replace of bins/range - same idea as Hist1.setBins(),
	// for elder's own per-axis auto-ranging (elder.growable_hist2d):
	// called only on an actual expansion of either (or both) axes,
	// never on an ordinary fill.
	void setBins(double[] bins, double leftX, double rightX, double leftY, double rightY) {
		data.bins = bins;
		data.left = leftX;
		data.right = rightX;
		data.bottom = leftY;
		data.top = rightY;
		++item_version;
	}

	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null)
	{
		return new Hist2Visualizer(old, item_version, backend, data.bins, 
								   data.bins_x, data.bins_y,  
								   data.left, data.right, data.bottom, data.top,
								   data.xlabel, data.ylabel);
	}
	override ulong getVersion() {
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}
	Data get_data() {
		return data;
	}

	// Hist2ProjectionSource overrides
	override bool projection_data_ready() {return true;}
	override Hist2ProjectionSource.Data get_projection_data() {
		return Hist2ProjectionSource.Data(data.bins, data.bins_x, data.bins_y,
			                              data.left, data.right, data.bottom, data.top);
	}
	string getXlabel() {
		return data.xlabel;
	}
	string getYlabel() {
		return data.ylabel;
	}

	override double get_bin_width() {
		double bin_width = (data.right-data.left)/data.bins_x;
		return bin_width;		
	}
	override double[3][] get_data(double[2] region) {
		double[3][] result;
		import std.stdio;
		auto file = File("fit.data","w+");
		double yold;
		double max;
		double xmax,ymax;
		foreach(i, bin; data.bins) {
			if (bin is double.init) continue;
			double xbin = i%data.bins_x;
			double ybin = i/data.bins_y;
			double x = data.left   + xbin*(data.right-data.left)/data.bins_x;
			if (x < region[0] || x > region[1]) continue;
			double y = data.bottom + ybin*(data.top-data.bottom)/data.bins_y;
			if (yold !is double.init && yold != ybin) {
				result ~= [xmax,ymax,1];
				file.writeln(xmax," ",ymax," ",1);
			}
			if (yold is double.init || yold != ybin || max < bin) {
				max = bin;
				xmax = x;
				ymax = y;
			}
			yold = ybin;
		}
		import std.stdio;
		writeln(result);
		return result;
	}


private:
	ulong item_version = 0;
	Data data;
}






class FileHistogramFactory : ItemFactory {
	override Item create(ref JSONValue json) {
		import std.stdio;
		return new FileHistogram(json);
	}
}

import graphics, functions;
class FileHistogram : Visual, Hist2ProjectionSource, FitDataSource, Item, HasProperties {
	struct Data {
		@SERIALIZE @EDITABLE string filename;
	}
	Data data;
	string xlabel = "";
	string ylabel = "";
	this(Data d)             { data = d; }
	this(ref JSONValue json) { data = deserialize!Data(json); }
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }
	// Item Interface
	override JSONValue toJSON()  { return serialize(data); }
	override string get_type()  { 
		return "histogram.FileHistogram"; 
	}
	override void reset() {
		++item_version;
	}
	override ulong getVersion() {
		need_to_reload();
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}

	// Visual Interface
	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null) {
		try {
			HistData hist_data = read_file(data.filename);
			dim = hist_data.dim;
			switch(hist_data.dim) {
				case 1:
					xlabel = hist_data.xlabel; 
					return new Hist1Visualizer(old, item_version, hist_data.data, hist_data.xlabel, hist_data.left, hist_data.right);
				break;
				case 2: 
					xlabel = hist_data.xlabel;
					ylabel = hist_data.ylabel;
					return new Hist2Visualizer(old, item_version, backend, hist_data.data, 
											   hist_data.bins_x, hist_data.bins_y, 
											   hist_data.left, hist_data.right, hist_data.bottom, hist_data.top,
											   hist_data.xlabel, hist_data.ylabel);
				break;
				default: return null; //assert(false);
			}
		} catch (Exception e) {
			import std.stdio;
			writeln("cannot read file: ", data.filename);
			return null;
		}
	}

	override double get_bin_width() {
		return bin_width;
	}
	override double[3][] get_data(double[2] region) {
		double left=region[0];
		double right=region[1];
		HistData hist_data = read_file(data.filename);
		bin_width = (hist_data.right-hist_data.left)/hist_data.data.length;
		dim = hist_data.dim;
		double[3][] result;
		if (hist_data.dim == 1) {
			foreach(idx, y; hist_data.data) {
				double x = hist_data.left+idx*(hist_data.right-hist_data.left)/hist_data.data.length;
				x += bin_width/2;
				if (x >= left && x < right) {
					import std.math;
					double[3] dp = [x,(y is double.init)?0:y,y>1?sqrt(y):1];
					result ~= dp;
				}
			}
		} else {
			throw new Exception("fit for 2D-histograms not implemented yet");
		}
		return result;
	}



	// Hist2ProjectionSource overrides
	bool projection_data_ready() {return dim == 2;}
	Hist2ProjectionSource.Data get_projection_data() {
		HistData hist_data = read_file(data.filename);
		if (hist_data.dim == 2) {
			return Hist2ProjectionSource.Data(hist_data.data, hist_data.bins_x, hist_data.bins_y,
				                              hist_data.left, hist_data.right, hist_data.bottom, hist_data.top);
		} 
		throw new Exception("Projection for 1D-histograms not implemented ");
	}
	string getXlabel() {
		return xlabel;
	}
	string getYlabel() {
		return xlabel;
	}



private:
	import std.datetime : abs, DateTime, hnsecs, SysTime;
	import std.datetime : Clock, seconds;		
	import std.file;

	ulong item_version = 0;
	SysTime _time_of_last_update;

	double bin_width;
	ulong dim;

	bool need_to_reload() {
		bool need_update = false;
		import std.stdio;
		// test different conditions that make reload necessary
		SysTime time_last_file_modification = timeLastModified(data.filename);
		SysTime time_of_last_update = _time_of_last_update;
		if (time_of_last_update == SysTime.init ) need_update = true;
		if (time_of_last_update < time_last_file_modification) need_update = true;
		_time_of_last_update = time_last_file_modification;

		if (need_update) ++item_version;
		return need_update;
	}	


}


interface Hist2ProjectionSource {
	struct Data {
		double[] bins;
		ulong bins_x, bins_y;
		double left,right, bottom,top;
	}
	bool projection_data_ready(); // sometimes a 2d projection source cannot deliver data, then it should return false here 
	Data get_projection_data();
	string getXlabel();
	string getYlabel();
}


class Hist2ProjectionFactory : ItemFactory {
	override Item create(ref JSONValue json) {
		import std.stdio;
		return new Hist2Projection(json);
	}
}

import graphics, functions;
class Hist2Projection : Visual, Hist1Export, FitDataSource, Item, HasProperties {
	import gate;
	struct Data {
		@SERIALIZE @EDITABLE string hist2name;
		@SERIALIZE @EDITABLE string gate1name;
	}
	Data data;
	string xlabel = "";
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }

	this(string hist2name, string gate1name) {
		data.hist2name = hist2name;
		data.gate1name = gate1name;
		item_version = 0;
	}
	this(ref JSONValue json) { 
		data = deserialize!Data(json); 
		item_version = 0;
	}

	void export_to_file(string filename, int rebin) {
		do_project();
		export_hist1_to_file(bins, left, right, filename, rebin);
	}


	// Item Interface
	override JSONValue toJSON()  { 
		return serialize(data); 
	}
	override string get_type()  { 
		return "histogram.Hist2Projection"; 
	}
	override void reset() {
		//target.reset();
	}
	override ulong getVersion() {
		// the source histogram or gate may have been removed (e.g. "rm") while this
		// projection still references it by name - same defensive in-check Hist2ProjectionBg's
		// own getVersion() already uses, instead of indexing session.items[] unchecked and
		// crashing with a RangeError on every redraw tick until this item is cleaned up too.
		import fairy, std.stdio;
		auto hist2_ptr = data.hist2name in session.items;
		auto gate_ptr  = data.gate1name in session.items;
		if (hist2_ptr is null || gate_ptr is null) {
			// Report once and deactivate, instead of silently returning an unchanged
			// version forever (which would just repeat this check, and the warning
			// below with it, on every redraw tick): create_visualizer() is only ever
			// re-invoked when getVersion() reports a version newer than the cached
			// visualizer's own, so bumping item_version (and dirty, since
			// create_visualizer() would otherwise just return its cached "old" on a
			// version bump alone) lets its un-caught do_project() throw drop this
			// item into draw_content()'s existing failed_item_names handling, which
			// removes it from every window currently showing it.
			if (!dirty) writeln("Hist2Projection: source or gate is missing - deactivating projection");
			dirty = true;
			return ++item_version;
		}
		if (source is null || region is null) {
			writeln("Hist2Projection: source or region is null");
			return 0;
		}

		// test if the item disappeared and a new item appeared under the same name
		auto test_source_item = cast(Visual)hist2_ptr.item;
		auto test_source      = cast(Hist2ProjectionSource)hist2_ptr.item;
		auto test_region      = cast(Gate1D)gate_ptr.item;
		if (test_source_item !is null && test_source !is null && test_source_item !is source_item) { // reset the source
			source_item = test_source_item;
			source      = test_source;
			source_version = -1;
		}
		if (test_region !is null && test_region !is region) region = test_region;

		if (source_version == -1 || (source_item.getVersion() > source_version)) {
			//import std.stdio;
			//writeln("source was updated");
			auto data = source.get_projection_data();
			integral_bindata.length = data.bins.length;
			for (long y = 0; y < data.bins_y; ++y) {
				for (long x = 0; x < data.bins_x; ++x) {
					if (region.data.direction == 1) {
						if (y==0) {
							if (data.bins[x] is double.init) integral_bindata[x] = 0;
							else integral_bindata[x] = data.bins[x];
						}
						else  {
							if (data.bins[x+y*data.bins_x] is double.init) integral_bindata[x+y*data.bins_x] = integral_bindata[x+(y-1)*data.bins_x];
							else integral_bindata[x+y*data.bins_x] = integral_bindata[x+(y-1)*data.bins_x] + data.bins[x+y*data.bins_x];
						}
					}
					if (region.data.direction == 0) {
						if (x==0) {
							if (data.bins[y*data.bins_x] is double.init) integral_bindata[y*data.bins_x] = 0;
							else integral_bindata[y*data.bins_x] = data.bins[y*data.bins_x];
						}
						else  {
							if (data.bins[x+y*data.bins_x] is double.init) integral_bindata[x+y*data.bins_x] = integral_bindata[(x-1)+y*data.bins_x];
							else integral_bindata[x+y*data.bins_x] = integral_bindata[(x-1)+y*data.bins_x] + data.bins[x+y*data.bins_x];
						}
					}
				}
			}
			source_version = source_item.getVersion();
			++item_version; // inceement version 
			dirty = true; // redraw is needed now
		}
		if (dirty == true ||
			(min != region.data.min+region.min_delta) ||
			(max != region.data.max+region.max_delta))
		{
			min = region.data.min+region.min_delta;
			max = region.data.max+region.max_delta;
			import std.algorithm;
			if (min > max) swap(min,max);
			//import std.stdio;
			//writeln("incement version");
			++item_version;
			dirty = true;
		}
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}

	void do_project() {
		import fairy;
		if ((data.hist2name in session.items) is null) {
			throw new Exception("Hist2Projection fails: no item (source histogram) with name " ~ data.hist2name);
		}
		if ((data.gate1name in session.items) is null) {
			throw new Exception("Hist2Projection fails: no item (gate) with name " ~ data.gate1name);
		}
		source_item = cast(Visual)session.items[data.hist2name].item;
		source      = cast(Hist2ProjectionSource)session.items[data.hist2name].item;
		region      = cast(Gate1D)session.items[data.gate1name].item;
		if (source is null) {
			throw new Exception("Hist2Projection fails: " ~ data.hist2name ~ " is not a Hist2");
		}
		if (region is null) {
			throw new Exception("Hist2Projection fails: " ~ data.gate1name ~ " is not a Gate1D");
		}
		import std.math;
		auto data = source.get_projection_data();
		if (region.data.direction == 1) {
			xlabel = source.getXlabel();
			double source_bin_width = (data.top-data.bottom)/data.bins_y;
			long n_bins = cast(long)floor((max-min)/source_bin_width);
			long min_y = cast(long)floor(data.bins_y*(min-data.bottom)/(data.top-data.bottom)-0.5);
			long max_y = min_y+n_bins;
			bins.length = data.bins_x;
			bins[] = 0.0;
			left   = data.left;
			right  = data.right;

			if (min_y >= cast(long)data.bins_y) min_y = cast(long)data.bins_y-1;
			if (max_y >= cast(long)data.bins_y) max_y = cast(long)data.bins_y-1;
			if (min_y >= max_y || max_y < 0) {
				bins[] = 0.0;
	 		} else {
				if (bins.length > 0 && integral_bindata.length > 0)
				for (long x = 0; x < data.bins_x; ++x) {
					if (min_y >= 0) {
						bins[x] = integral_bindata[x+max_y*data.bins_x] 
						        - integral_bindata[x+min_y*data.bins_x]; 
					} else {
						bins[x] = integral_bindata[x+max_y*data.bins_x]; 						
					}
				}
	 		} 
		}
		if (region.data.direction == 0) {
			xlabel = source.getYlabel();
			double source_bin_width = (data.right-data.left)/data.bins_x;
			long n_bins = cast(long)floor((max-min)/source_bin_width);
			long min_x = cast(long)floor(data.bins_x*(min-data.left)/(data.right-data.left)-0.5);                     //y = bottom+idx*(top-bottom)/bins-0.5_y
			long max_x = min_x+n_bins; 
			bins.length = data.bins_y;
			bins[] = 0.0;
			left  = data.bottom;
			right = data.top;

			if (min_x >= cast(long)data.bins_x) min_x = cast(long)data.bins_x-1;
			if (max_x >= cast(long)data.bins_x) max_x = cast(long)data.bins_x-1;
			if (min_x >= max_x || max_x < 0) {
				bins[] = 0.0;
	 		} else {
				if (bins.length > 0 && integral_bindata.length > 0)
				for (long y = 0; y < data.bins_y; ++y) {
					if (min_x >= 0) {
						bins[y] = integral_bindata[max_x+y*data.bins_x] 
						        - integral_bindata[min_x+y*data.bins_x]; 
					} else {
						bins[y] = integral_bindata[max_x+y*data.bins_x];
					}
				}
	 		}
		}		
	}

	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null) {
		if (old !is null && !dirty) {
			return old;
		}

		do_project();

		dirty = false;
		return new Hist1Visualizer(null, 1, bins, xlabel, left, right);
	}

	// FitDataSource override
	override double get_bin_width() {
		double bin_width = (right-left)/bins.length;
		return bin_width;
	}
	override double[3][] get_data(double[2] region) {
		if (bins is null || bins.length==0) {
			do_project();
		}
		double bin_width = (right-left)/bins.length;
		double[3][] result;
		foreach(idx, y; bins) {
			double x = left+idx*(right-left)/bins.length;
			x += bin_width/2;
			if (x >= region[0] && x < region[1]) {
				import std.math;
				double[3] dp = [x,(y is double.init)?0:y,y>1?sqrt(y):1];
				result ~= dp;
			}
		}
		return result;
	}



private:
	long source_version = -1;
	double[] integral_bindata;

	bool dirty = true;
	long item_version;
	double[] bins;
	double min,max;
	double left, right;

	Visual source_item;
	Hist2ProjectionSource source;
	Gate1D region;
}


//////////////////////////////////////////////////////////////////////////////////////////////
// Hist2ProjectionBg: like Hist2Projection, but sums a peak region and subtracts one or more
// background regions (scaled to the peak's width) from it, with explicitly tracked per-bin
// error bars (independent Poisson error propagation: e_bin = sqrt(var_peak + c^2*var_bg), where
// c = peak_width/background_width is the same scale factor applied to the background sum).
//////////////////////////////////////////////////////////////////////////////////////////////

// An inclusive integer bin-index range along the projection axis; lo>hi means empty/invalid.
private struct ProjBinRange { long lo = 0, hi = -1; }

// Converts a 1D region [gmin,gmax] (already gate.data.min+min_delta / gate.data.max+max_delta,
// i.e. in world units along one axis of a 2D histogram) into an inclusive integer bin-index
// range, using the exact same floor(idx-0.5)/width-derived rounding Hist2Projection.do_project()
// already uses for its single gate, so a peak/background region placed at a given canvas
// position always rounds to the same bins a plain (non-background-subtracted) projection would.
// Returns an empty range (lo>hi) if invalid, degenerate, or fully outside [0,axis_bins).
private ProjBinRange gate_bin_range(double gmin, double gmax, double axis_bottom, double axis_top, ulong axis_bins) {
	import std.math, std.algorithm;
	if (axis_bins == 0 || axis_top <= axis_bottom) return ProjBinRange(0,-1);
	if (gmin > gmax) swap(gmin,gmax);
	double bin_width = (axis_top-axis_bottom)/axis_bins;
	long n_bins = cast(long)floor((gmax-gmin)/bin_width);
	long lo_excl = cast(long)floor(axis_bins*(gmin-axis_bottom)/(axis_top-axis_bottom)-0.5);
	long hi_incl = lo_excl + n_bins;
	if (lo_excl >= cast(long)axis_bins) lo_excl = cast(long)axis_bins-1;
	if (hi_incl >= cast(long)axis_bins) hi_incl = cast(long)axis_bins-1;
	if (lo_excl >= hi_incl || hi_incl < 0) return ProjBinRange(0,-1);
	long lo = lo_excl+1;
	if (lo < 0) lo = 0;
	return ProjBinRange(lo, hi_incl);
}

// Merges a set of inclusive bin ranges into their union, as the minimal set of disjoint,
// non-adjacent ranges (adjacent ranges, e.g. [0,3] and [4,7], are merged into one, so touching
// background regions are not double-counted).
private ProjBinRange[] merge_bin_ranges(ProjBinRange[] ranges) {
	import std.algorithm, std.array;
	auto valid = ranges.filter!(r => r.lo <= r.hi).array;
	if (valid.length == 0) return [];
	valid.sort!((a,b) => a.lo < b.lo);
	ProjBinRange[] merged;
	foreach (r; valid) {
		if (merged.length == 0 || r.lo > merged[$-1].hi+1) {
			merged ~= r;
		} else if (r.hi > merged[$-1].hi) {
			merged[$-1].hi = r.hi;
		}
	}
	return merged;
}

// Removes every bin covered by p from each range in ranges (splitting a range into up to two
// pieces if p falls in the middle of it) -- implements the rule that on peak/background overlap
// the peak wins and the background's effective width shrinks accordingly.
private ProjBinRange[] subtract_bin_range(ProjBinRange[] ranges, ProjBinRange p) {
	if (p.lo > p.hi) return ranges;
	ProjBinRange[] result;
	foreach (r; ranges) {
		if (r.hi < p.lo || r.lo > p.hi) { result ~= r; continue; }
		if (r.lo < p.lo) result ~= ProjBinRange(r.lo, p.lo-1);
		if (r.hi > p.hi) result ~= ProjBinRange(p.hi+1, r.hi);
	}
	return result;
}

// Sums integral[] (a cumulative sum along the projection axis, see rebuild_integral_from() below)
// over the inclusive bin range r, for the output column/row `col`. integral[] is always laid out
// as a flat bins_x*bins_y array (idx = x+y*bins_x), the same convention Hist2Projection already
// uses, regardless of which axis is actually the projection axis.
private double projection_range_sum(const double[] integral, ulong bins_x, int direction, ulong col, ProjBinRange r) {
	if (r.lo > r.hi) return 0.0;
	ulong hi_idx = (direction==1) ? (col + cast(ulong)r.hi*bins_x) : (cast(ulong)r.hi + col*bins_x);
	double total = integral[hi_idx];
	if (r.lo > 0) {
		ulong lo_idx = (direction==1) ? (col + cast(ulong)(r.lo-1)*bins_x) : (cast(ulong)(r.lo-1) + col*bins_x);
		total -= integral[lo_idx];
	}
	return total;
}

class Hist2ProjectionBgFactory : ItemFactory {
	override Item create(ref JSONValue json) {
		return new Hist2ProjectionBg(json);
	}
}

class Hist2ProjectionBg : Visual, Hist1Export, FitDataSource, Item, HasProperties {
	import gate;
	struct Data {
		@SERIALIZE @EDITABLE string hist2name;
		@SERIALIZE @EDITABLE string peak_gatename;
		@SERIALIZE         string[] bg_gatenames; // not @EDITABLE: array fields aren't supported by the generic properties editor
	}
	Data data;
	string xlabel = "";
	override void visitEditableFields(FieldVisitor v) { item.visitEditableFields(data, v); }

	this(string hist2name, string peak_gatename, string[] bg_gatenames) {
		data.hist2name = hist2name;
		data.peak_gatename = peak_gatename;
		data.bg_gatenames = bg_gatenames.dup;
		item_version = 0;
	}
	this(ref JSONValue json) {
		data = deserialize!Data(json);
		item_version = 0;
	}

	void export_to_file(string filename, int rebin) {
		do_project();
		export_hist1_to_file(bins, left, right, filename, rebin);
	}

	// Item interface
	override JSONValue toJSON()  { return serialize(data); }
	override string get_type()  { return "histogram.Hist2ProjectionBg"; }
	override void reset() {}
	override ulong getVersion() {
		import fairy, std.stdio;
		auto hist2_ptr = data.hist2name in session.items;
		auto peak_ptr  = data.peak_gatename in session.items;
		if (hist2_ptr is null || peak_ptr is null) {
			// Report once and deactivate - see the matching comment on
			// Hist2Projection.getVersion() for why bumping item_version
			// and dirty (instead of returning an unchanged version
			// forever) is what actually stops this from being retried on
			// every redraw tick: it lets create_visualizer()'s own
			// do_project()/try-catch report this and drop the item from
			// every window currently showing it.
			if (!dirty) writeln("Hist2ProjectionBg: source or peak gate is missing - deactivating projection");
			dirty = true;
			return ++item_version;
		}
		auto test_source_item = cast(Visual)hist2_ptr.item;
		auto test_source      = cast(Hist2ProjectionSource)hist2_ptr.item;
		auto test_peak        = cast(Gate1D)peak_ptr.item;
		if (test_source_item !is null && test_source !is null && test_source_item !is source_item) {
			source_item    = test_source_item;
			source         = test_source;
			source_version = -1;
		}
		if (test_peak !is null) peak_gate = test_peak;
		if (source is null || peak_gate is null) return item_version;

		bg_gates.length = data.bg_gatenames.length;
		foreach(i, name; data.bg_gatenames) {
			auto ptr = name in session.items;
			bg_gates[i] = (ptr !is null) ? cast(Gate1D)ptr.item : null;
		}

		if (source_version == -1 || source_item.getVersion() > source_version || cached_direction != peak_gate.data.direction) {
			auto srcdata = source.get_projection_data();
			rebuild_integral_from(srcdata, peak_gate.data.direction);
			cached_direction = peak_gate.data.direction;
			source_version   = source_item.getVersion();
			++item_version;
			dirty = true;
		}

		double new_peak_min = peak_gate.data.min + peak_gate.min_delta;
		double new_peak_max = peak_gate.data.max + peak_gate.max_delta;
		bool gates_changed = (new_peak_min !is peak_min_cached) || (new_peak_max !is peak_max_cached);
		if (bg_min_cached.length != bg_gates.length) {
			bg_min_cached.length = bg_gates.length;
			bg_max_cached.length = bg_gates.length;
			gates_changed = true;
		}
		foreach(i, g; bg_gates) {
			double bmin = (g !is null) ? g.data.min+g.min_delta : double.init;
			double bmax = (g !is null) ? g.data.max+g.max_delta : double.init;
			if (bmin !is bg_min_cached[i] || bmax !is bg_max_cached[i]) gates_changed = true;
			bg_min_cached[i] = bmin;
			bg_max_cached[i] = bmax;
		}
		if (gates_changed) {
			peak_min_cached = new_peak_min;
			peak_max_cached = new_peak_max;
			++item_version;
			dirty = true;
		}
		return item_version;
	}
	override void overrideVersion(ulong new_version) {
		item_version = new_version;
	}

	// Visual interface
	override Visualizer create_visualizer(BackendInterface backend, Visualizer old = null) {
		if (old !is null && !dirty) return old;
		try {
			do_project();
		} catch (Exception e) {
			import std.stdio;
			writeln("cannot create visualizer for ", data.hist2name, " background-subtracted projection: ", e.msg);
			dirty = false;
			return null;
		}
		dirty = false;
		return new Hist1ErrorBarVisualizer(null, item_version, bins, bin_errors, xlabel, left, right);
	}

	// FitDataSource interface
	override double get_bin_width() {
		return (right-left)/bins.length;
	}
	override double[3][] get_data(double[2] region) {
		do_project();
		double bin_width = (right-left)/bins.length;
		double[3][] result;
		foreach(idx, y; bins) {
			double x = left+idx*(right-left)/bins.length;
			x += bin_width/2;
			if (x >= region[0] && x < region[1]) {
				// floored at 1 only for the fitter, which divides by this value -- the real,
				// possibly-smaller propagated error is still what's stored/drawn/exported.
				double err = (bin_errors[idx] > 1.0) ? bin_errors[idx] : 1.0;
				double[3] dp = [x, y, err];
				result ~= dp;
			}
		}
		return result;
	}

	void do_project() {
		import fairy, std.algorithm, std.math;
		auto hist2_ptr = data.hist2name in session.items;
		if (hist2_ptr is null) throw new Exception("Hist2ProjectionBg fails: no item (source histogram) with name " ~ data.hist2name);
		auto peak_ptr = data.peak_gatename in session.items;
		if (peak_ptr is null) throw new Exception("Hist2ProjectionBg fails: no item (peak gate) with name " ~ data.peak_gatename);

		source_item = cast(Visual)hist2_ptr.item;
		source      = cast(Hist2ProjectionSource)hist2_ptr.item;
		peak_gate   = cast(Gate1D)peak_ptr.item;
		if (source is null) throw new Exception("Hist2ProjectionBg fails: " ~ data.hist2name ~ " is not a Hist2");
		if (peak_gate is null) throw new Exception("Hist2ProjectionBg fails: " ~ data.peak_gatename ~ " is not a Gate1D");

		bg_gates.length = data.bg_gatenames.length;
		foreach(i, name; data.bg_gatenames) {
			auto ptr = name in session.items;
			auto g = (ptr !is null) ? cast(Gate1D)ptr.item : null;
			if (g !is null && g.data.direction != peak_gate.data.direction) {
				throw new Exception("Hist2ProjectionBg fails: background gate \"" ~ name ~ "\" has a different direction than the peak gate \"" ~ data.peak_gatename ~ "\"");
			}
			bg_gates[i] = g;
		}

		auto srcdata = source.get_projection_data();
		int direction = peak_gate.data.direction;
		ulong bins_x = srcdata.bins_x;
		ulong region_bins = (direction==1) ? srcdata.bins_y : srcdata.bins_x;
		ulong out_bins     = (direction==1) ? srcdata.bins_x : srcdata.bins_y;
		double axis_bottom = (direction==1) ? srcdata.bottom : srcdata.left;
		double axis_top    = (direction==1) ? srcdata.top    : srcdata.right;

		if (integral_bindata.length != srcdata.bins.length || cached_direction != direction) {
			rebuild_integral_from(srcdata, direction);
			cached_direction = direction;
		}

		if (direction==1) { xlabel = source.getXlabel(); left = srcdata.left;   right = srcdata.right; }
		else              { xlabel = source.getYlabel(); left = srcdata.bottom; right = srcdata.top; }

		double peak_min = peak_gate.data.min + peak_gate.min_delta;
		double peak_max = peak_gate.data.max + peak_gate.max_delta;
		ProjBinRange peak_range = gate_bin_range(peak_min, peak_max, axis_bottom, axis_top, region_bins);

		ProjBinRange[] bg_ranges;
		foreach (g; bg_gates) {
			if (g is null) continue; // missing/renamed background gate -- treat as nonexistent
			double bmin = g.data.min + g.min_delta;
			double bmax = g.data.max + g.max_delta;
			auto r = gate_bin_range(bmin, bmax, axis_bottom, axis_top, region_bins);
			if (r.lo <= r.hi) bg_ranges ~= r;
		}
		auto bg_final = subtract_bin_range(merge_bin_ranges(bg_ranges), peak_range);

		long peak_width = (peak_range.lo <= peak_range.hi) ? (peak_range.hi-peak_range.lo+1) : 0;
		long bg_width = 0;
		foreach (r; bg_final) bg_width += r.hi-r.lo+1;
		double c = (bg_width > 0) ? cast(double)peak_width/bg_width : 0.0; // 0 means "no usable background -- skip subtraction"

		bins.length = out_bins;
		bin_errors.length = out_bins;
		if (peak_width == 0) {
			bins[] = 0.0;
			bin_errors[] = 0.0;
			return;
		}
		foreach (col; 0 .. out_bins) {
			double peak_sum = projection_range_sum(integral_bindata, bins_x, direction, col, peak_range);
			double bg_sum = 0.0;
			foreach (r; bg_final) bg_sum += projection_range_sum(integral_bindata, bins_x, direction, col, r);
			double var_peak = max(0.0, peak_sum); // Poisson: variance == counts; clamped defensively
			double var_bg   = max(0.0, bg_sum);   // in case the source isn't a plain counts histogram
			bins[col]       = peak_sum - c*bg_sum;
			bin_errors[col] = sqrt(var_peak + c*c*var_bg);
		}
	}

private:
	// (Re)builds integral_bindata as a cumulative sum of srcdata.bins along the given direction's
	// projection axis (double.init bins count as 0) -- the exact same recurrence
	// Hist2Projection.getVersion() already uses, just parameterized by direction so it can be
	// reused for either axis.
	void rebuild_integral_from(Hist2ProjectionSource.Data srcdata, int direction) {
		integral_bindata.length = srcdata.bins.length;
		ulong bins_x = srcdata.bins_x, bins_y = srcdata.bins_y;
		if (direction == 1) {
			for (long y = 0; y < bins_y; ++y) {
				for (long x = 0; x < bins_x; ++x) {
					auto idx = x + y*bins_x;
					double v = srcdata.bins[idx];
					if (y == 0) integral_bindata[idx] = (v is double.init) ? 0 : v;
					else {
						double prev = integral_bindata[x + (y-1)*bins_x];
						integral_bindata[idx] = (v is double.init) ? prev : prev + v;
					}
				}
			}
		} else {
			for (long y = 0; y < bins_y; ++y) {
				for (long x = 0; x < bins_x; ++x) {
					auto idx = x + y*bins_x;
					double v = srcdata.bins[idx];
					if (x == 0) integral_bindata[idx] = (v is double.init) ? 0 : v;
					else {
						double prev = integral_bindata[(x-1) + y*bins_x];
						integral_bindata[idx] = (v is double.init) ? prev : prev + v;
					}
				}
			}
		}
	}

	long source_version = -1;
	int cached_direction = -1;
	double[] integral_bindata;

	bool dirty = true;
	long item_version;
	double[] bins;
	double[] bin_errors;
	double left, right;

	Visual source_item;
	Hist2ProjectionSource source;
	Gate1D peak_gate;
	Gate1D[] bg_gates;

	double peak_min_cached = double.init, peak_max_cached = double.init;
	double[] bg_min_cached, bg_max_cached;
}













struct HistData {
	double[] data;
	ulong    dim;
	string xlabel;
	double left, right;
	string ylabel;
	double bottom, top;
	ulong bins_x, bins_y;
}
auto read_file(string filename) {
	//import std.random, std.math;
	//auto histo = new double[10000];
	//foreach(i, ref bin; histo) {
	//	double x = 6.0*(-0.5*histo.length+i)/histo.length;
	//	bin = 400.0*exp(-(x*x))-200;
	//	bin -= uniform(0,50);
	//}
	//return histo;

	import std.stdio, std.file, std.algorithm, std.array, std.conv;

	try {
		//if (filename.endsWith(".mtx")) {
		//	return read_mtx_file(filename);
		//}

		//auto file = open_file(filename);
		// reading content from file
		double hist_left, hist_right, hist_bottom, hist_top;
		double[] bin_data;
		ulong max_width = 0;
		bool has_fairy_header_1d = false;
		bool has_fairy_header_2d = false;
		string xlabel, ylabel;
		foreach(line; readText!string(filename).split("\n"))	{
			if (line.startsWith("#")) {
				import std.format;
				// read something like this
				//# 2 500 0 0 3 500 1 0 3
				int dim, nbins;
				string name;
				double left, binwidth;
				int nbinsx, nbinsy;
				double bottom, binheight;
				if (!(has_fairy_header_1d || has_fairy_header_2d)) {
					try { // try to read 2d fairy histogram
						line.dup.formattedRead("# %s %s %s %s %s %s %s %s %s", dim, nbinsx, xlabel, left,   binwidth, 
							                                                    nbinsy, ylabel, bottom, binheight);
						hist_left = left;
						hist_right = left+binwidth*nbinsx;
						hist_bottom = bottom;
						hist_top    = bottom+binheight*nbinsy;
						if (hist_left !is double.init && hist_right !is double.init &&
							hist_bottom !is double.init && hist_top !is double.init) {
							has_fairy_header_2d = true;
							//writeln("read 2d fairy header");
						}
						//writeln("left = ", hist_left, " right = ", hist_right, "\r");
					} catch (Exception e) {
					//writeln("Exception caught\r");
					}
				}
				if (!(has_fairy_header_1d || has_fairy_header_2d)) {
					try { // try to read 1d fairy histogram
						line.dup.formattedRead("# %s %s %s %s %s", dim, nbins, name, left, binwidth);
						hist_left = left;
						hist_right = left+binwidth*nbins;
						if (hist_left !is double.init && hist_right !is double.init) {
							has_fairy_header_1d = true;
							//writeln("read 1d fairy header");
						}
						//writeln("left = ", hist_left, " right = ", hist_right, "\r");
					} catch (Exception e) {
						//writeln("Exception caught\r");
					}
				}
			}

			if (!line.startsWith("#") && line.length > 0) {
				ulong width = 0;
				foreach(number; split(line.dup(), " ")) {
					if (number.length > 0) {
						try {
							if (number.length==1 && number[0]=='_') {
								bin_data ~= double.init;
							} else {
								double value = std.conv.to!double(number);
								bin_data ~= value;
							}
						} catch(Exception e) {
							bin_data ~= double.init;
						}
						++width;
					}
				}
				max_width = max(max_width, width);
			}

			//if (!line.startsWith("#") && line.length > 0) {
			//	foreach(number; split(line.dup(), " ")) {
			//		if (number.length > 0) {
			//			bin_data ~= std.conv.to!double(number);
			//		}
			//	}
			//}
		}
		//file.close();

		// some heuristics to find the correct way to interpret the data
		// is first column only increasing?
		//if (max_width == 2 && 
		//	(bin_data.length%2) == 0 ) { // sparse 1d histogram
		//	double min_gap;
		//	bool only_increasing = true;
		//	if (bin_data.length > 4)
		//	foreach(idx; 2..bin_data.length/2) {
		//		double gap = bin_data[idx]-bin_data[idx-2];
		//		if (gap <= 0) {
		//			only_increasing = false;
		//			break;
		//		}
		//		if (min_gap is min_gap.init || min_gap > gap) {
		//			min_gap = gap;
		//		}
		//	}
		//	if ()
		//}
		// did we read a 1d histogram?
		ulong dim = 0;
		if (max_width == 1 || max_width == bin_data.length) {
			dim = 1;
			if (!has_fairy_header_1d) {
				hist_left = 0;
				hist_right = bin_data.length;
			}
			return HistData(bin_data, dim, xlabel, hist_left, hist_right);
		} else if (bin_data.length % max_width == 0) {
			dim = 2;
			ulong w = max_width;
			ulong h = bin_data.length / max_width;
			if (!has_fairy_header_2d) {
				hist_left = 0;
				hist_right = w;
				hist_bottom = 0;
				hist_top = h;
			}
			//foreach(ref bin; bin_data) {
			//	if (bin == 0) {
			//		bin = double.init;
			//	}
			//}
			return HistData(bin_data, dim, xlabel, hist_left, hist_right, ylabel, hist_bottom, hist_top, w, h);
		}
		return HistData();
		//// if the file didn't contain left/right information
		//if (hist_left is double.init || hist_right is double.init) {
		//	hist_left = 0;
		//	hist_right = bin_data.length;
		//}
		////writeln("read file left=",hist_left,"   right=",hist_right,"\r");
		//_dim = 1;
		//return HistData(bin_data, hist_left, hist_right);
	} catch (Exception e) {
		writeln("Can not read file ", filename, "\r");
		return HistData();
	}
}


















class Hist1Visualizer : Visualizer, Hist1Stats
{
public:

	import std.stdio;
	this(Visualizer old, ulong itemversion,/+ulong colorIdx, +/double[] data, string xlabel, double left, double right)//, string xlabel = null, string ylabel = null)
	{
		//writeln("Hist1Visualizer constructor ", left, " ", right);
		ulong dim;
		//super(colorIdx, dim=1);
		super(itemversion, dim=1);
		_bin_data = data.idup;
		_left     = left;
		_right    = right;
		double binwidth = (right-left)/data.length;
		double min, max;
		foreach(i,v;_bin_data) { // find highest and lowest populated bin position
			if (v is double.init || v == 0) continue;
			double pos = _left + i*(_right-_left)/_bin_data.length;
			if (min is double.init) min = pos;
			if (max is double.init || pos+binwidth > max) max = pos+binwidth;
		}
		if (min !is double.init && max !is double.init) {
			// no margin added here -- margin is applied uniformly in fit_content_x()/
			// fit_content_y() (see CanvasProperties.margin_percent_x/y), independent of
			// zoom mode.
		} else {
			min = 0;
			max = _bin_data.length;
		}
		_min = min;
		_max = max;
		_mipmap_data = make_mipmap_data();
		_xlabel = xlabel;
		import std.conv;
		_ylabel = "counts ["~binwidth.to!string~"]";
	}

	// for Hist1Stats interface
	bool get_stats(out double mean, out double stddev, out double counts, double left, double right) {
		return get_stats_hist1(_bin_data, _left, _right, left, right, mean, stddev, counts);
	}

	// called by draw_content() (see graphics.d) with the displaying window's selected color
	// before each draw() -- note this is set per-window, not per-item: the same histogram shown
	// in two windows gets its own Hist1Visualizer instance per window (see CanvasPainter.
	// visualizers), so there is no cross-window interference from storing it here.
	import color : LineColor;
	void set_line_color(LineColor c) {
		_line_color = c;
	}

	//override string getLabelX() {
	//	return _xlabel;
	//}
	//override string getLabelY() {
	//	return _ylabel;
	//}
	//import cairo.Context, cairo.Surface;
	import graphics, transform;
	@trusted override void draw(BackendInterface d, in Transform[3] t, bool modified) const  
	{
		//writeln("Hist1Visualizer draw");

		//import primitives;
		if (_bin_data is null) {
			return;
		}
		try {
			//auto pixel_width = t[0].pixel_width;
			//auto bin_width = getBinWidth;
			//double line_width = t[0].world2canvas_delta(1);
			//d.set_color(0.0,0.0,0.0);
			//d.set_line_width(line_width);
			//foreach(bin, content; _bin_data) {
			//	double x =  t[0].world2canvas(t[0].log(bin));
			//	double y0 = t[1].world2canvas(t[1].log(0));
			//	double y1 = t[1].world2canvas(t[1].log(content));
			//	d.rectangle(x,y0,x+line_width,y1);
			//	d.fill();
			//}
			double line_width = 2.0;
			import color;
			uint line_rgb = color.line_color(_line_color);
			if (modified) { // hist1 visualiser modifies by filling the area under the histogram
				uint fill_rgb = color.fill_color(_line_color);
				d.set_color(((fill_rgb>>16)&0xff)/255.0, ((fill_rgb>>8)&0xff)/255.0, (fill_rgb&0xff)/255.0);
				drawMixedHistogram(d,t, _left,_right, _bin_data, _mipmap_data, line_width, true);
			}
			d.set_color(((line_rgb>>16)&0xff)/255.0, ((line_rgb>>8)&0xff)/255.0, (line_rgb&0xff)/255.0);
			drawMixedHistogram(d,t, _left,_right, _bin_data, _mipmap_data, line_width, false);
		} catch(Exception e) {
			import std.stdio;
			writeln ("there was an Exception: ", e.file, ":", e.line, " -> ", e.msg, "\r");
		}
	}

	override string getXlabel() {
		return _xlabel;
	}

	override string getYlabel() {
		return _ylabel;
	}

	double getBinWidth() const pure
	{
		return (_right - _left) / _bin_data.length;
	}

	override double getValue(double x, double y) {
		auto x_idx = ((x-_left)*_bin_data.length/(_right-_left));
		if (x_idx > 0 && x_idx < _bin_data.length) {
			return _bin_data[cast(uint)x_idx];
		}
		return double.init;
	}

	override bool get_leftright(out double[2] lr, in Transform[3] t, bool zoom = false) 
	{
		import std.stdio;
		if (zoom) {
			if (_min is double.init || _max is double.init) return get_leftright(lr,t,false);
			if (t[0].logscale && _min <= 0 && _max <= 0) return false;
			if (_min == _max)                      return false;
			lr[0] = t[0].log(_min, getBinWidth()/2.0);
			lr[1] = t[0].log(_max);
			return true;
		} else {
			if (t[0].logscale && _left <= 0 && _right <= 0) return false;
			if (_left == _right)                      return false;
			lr[0] = t[0].log(_left, getBinWidth()/2.0);
			lr[1] = t[0].log(_right);
			return true;
		}
	}

	override bool get_bottomtop_in_leftright(out double[2] bt, in double[2] lr, in Transform[3] t, bool zoom = false) 
	{
		assert(lr[0] !is double.init);
		assert(lr[1] !is double.init);
		import std.stdio;
		if (_bin_data is null) {
			return false;
		}
		if (_bin_data.length == 0) {
			return false;
		}
		if (_left is _left.init || _right is _right.init) {
			return false;
		}


		import std.math, std.algorithm;
		double left = lr[0];
		double right = lr[1];
		if (t[0].logscale) { // special treatment for logx case
			right = exp(right);
			left = exp(left);
		}

		// transform into bin numbers
		left  = (left-_left)/getBinWidth();
		right = (right-_left)/getBinWidth();

		// prevent overflow when converting to in further down in the code
		if (left >= int.max/2) left = int.max/2;
		if (right >= int.max/2) right = int.max/2;


		if (left >= _bin_data.length || right <= 0) {
			return false;
		}

		int leftbin  = max(cast(int)left,0);
		int rightbin = min(cast(int)(right+1),_bin_data.length);
		if (leftbin > rightbin) {
			import std.stdio;
			writeln("unexpected leftbin,rightbin: ", leftbin, "," , rightbin, " ", _bin_data.length, "\r");
			return false;
		}
		import std.algorithm;
		auto good_bins = _bin_data[leftbin..rightbin].filter!(bin=>bin !is double.init);
		if (good_bins.empty) return false;
		
		double maximum = good_bins.maxElement();
		double minimum = good_bins.minElement();

		if (t[1].logscale) {
			import std.stdio;
			auto bins_larger_0 = good_bins.filter!(x=>x>0.0);
			double minimum_larger_0;
			if (bins_larger_0.empty) return false;
			minimum_larger_0 = good_bins.filter!(x=>x>0.0).minElement();
			//writeln("minimumminimum_larger_0 = ", minimum_larger_0);
			bt[0] = t[1].log(minimum/2.0, minimum_larger_0/2.0);
			bt[1] = t[1].log(maximum    , minimum_larger_0/2.0);
			return true;
		}
		bt[0] = minimum;
		bt[1] = maximum;
		return true;
	}


private:

	/////////////////////////////////////////////////////////
	// calculate mipmap data from _bin_data
	// has to be pure to be allowed to return immutable
	immutable(MinMax[][]) make_mipmap_data() pure 
	{
		if (_bin_data is null) {
			return null;
		}
		import std.algorithm, std.stdio;
		auto mipmap_data = new MinMax[][0];
		for (int idx = 0;; ++idx) {
			if (idx == 0) {
				// special case for histograms with only 1 bin
				if (_bin_data.length == 1) {
					mipmap_data ~= new MinMax[1];
					mipmap_data[$-1][0].min = mipmap_data[$-1][0].max = _bin_data[0];
				} else {
					mipmap_data ~= new MinMax[_bin_data.length-1];
					foreach(n, ref mip; mipmap_data[$-1]) {
						mip.min = min(_bin_data[n],_bin_data[n+1]);
						mip.max = max(_bin_data[n],_bin_data[n+1]);
					}
				}
			} else {
				auto parent_len = mipmap_data[idx-1].length;
				if (parent_len == 1) {
					break;
				}
				mipmap_data ~= new MinMax[(mipmap_data[idx-1].length+1) / 2];
				foreach(n, ref mip; mipmap_data[$-1]) {
					auto n2 = n*2, n2_plus_1 = n2+1;
					if (n2_plus_1 >= mipmap_data[idx-1].length) {
						n2_plus_1 = n2;
					}
					double minA = mipmap_data[idx-1][n2].min;
					double minB = mipmap_data[idx-1][n2_plus_1].min;
					if (minA is double.init || minB < minA) mip.min = minB;
					else mip.min = minA;

					double maxA = mipmap_data[idx-1][n2].max;
					double maxB = mipmap_data[idx-1][n2_plus_1].max;
					if (maxA is double.init || maxB > maxA) mip.max = maxB;
					else mip.max = maxA;
				}
			}
		}
		return mipmap_data;
	}

private: // state	
	immutable(double[]) _bin_data;
	immutable(double) _left, _right;

	// mipmap data // TODO implement
	struct MinMax {double min; double max;} ;
	immutable(MinMax[][]) _mipmap_data;
	immutable(double) _min, _max; // left of _min  and right of _max all bins are empty 

	string _xlabel;
	string _ylabel;
	import color : LineColor;
	LineColor _line_color = LineColor.blue;
}

// Draws exactly like Hist1Visualizer (reusing its draw() via super.draw()), but additionally
// overlays a vertical error-bar line (no caps, same style XYDataVisualizer already uses for its
// data points) at the center of every bin that is currently rendered individually rather than
// folded into a mipmap level -- an error bar on top of a mipmap'd min/max band would be
// misleading, since that band no longer represents a single bin's value. Only Hist2ProjectionBg
// constructs this (it is the only Item with per-bin error bars to show); Hist1Visualizer itself
// is untouched, so no other histogram's rendering is affected by this class existing.
class Hist1ErrorBarVisualizer : Hist1Visualizer {
public:
	this(Visualizer old, ulong itemversion, double[] data, double[] errors, string xlabel, double left, double right) {
		super(old, itemversion, data, xlabel, left, right);
		_errors = errors.idup;
	}

	import graphics, transform;
	@trusted override void draw(BackendInterface d, in Transform[3] t, bool modified) const {
		super.draw(d, t, modified);
		if (_bin_data is null || _errors is null || _bin_data.length == 0) return;
		try {
			double bin_width = (_right-_left)/_bin_data.length;
			double x_start = t[0].exp(t[0].min);
			double index = (x_start-_left)/bin_width;
			if (index < 0) index = 0;
			uint idx_start = cast(uint)index;
			if (idx_start >= _bin_data.length) return;

			import color;
			uint line_rgb = color.line_color(_line_color);
			d.set_color(((line_rgb>>16)&0xff)/255.0, ((line_rgb>>8)&0xff)/255.0, (line_rgb&0xff)/255.0);
			d.set_line_width(2.0);

			foreach (idx; idx_start .. _bin_data.length) {
				double xleft  = _left + idx*bin_width;
				double xright = xleft + bin_width;
				double cx1 = t[0].world2canvas(t[0].log(xleft));
				double cx2 = t[0].world2canvas(t[0].log(xright));
				if (cx2-cx1 >= d.get_line_width()) { // skip bins currently folded into a mipmap level
					double value = _bin_data[idx];
					double err   = _errors[idx];
					if (value !is double.init && err !is double.init && err > 0) {
						double xcenter = xleft + 0.5*bin_width;
						double cx = t[0].world2canvas(t[0].log(xcenter));
						double cy_lo = t[1].world2canvas(t[1].log(value-err));
						double cy_hi = t[1].world2canvas(t[1].log(value+err));
						import std.algorithm : swap;
						if (cy_hi < cy_lo) swap(cy_lo,cy_hi);
						d.vertical_line(cx, cy_lo, cy_hi);
					}
				}
				if (t[0].log(xright) > t[0].max) break;
			}
			d.stroke();
		} catch (Exception e) {
			import std.stdio;
			writeln("there was an Exception: ", e.file, ":", e.line, " -> ", e.msg, "\r");
		}
	}

private:
	immutable(double[]) _errors;
}

import transform;
void drawMixedHistogram(T, MinMax)(BackendInterface d, Transform[3] t, double min, double max, immutable(T[]) bins, immutable(MinMax[][]) mipmap, double line_width, bool filled = true) {
	if (bins is null) {
		import std.stdio;
		writeln("********************   drawHistogram bins is null\r");
		return ;
	}
	if (bins.length == 0) {
		import std.stdio;
		writeln("********************   drawHistogram bins.length == 0\r");
		return ;
	}
	if (min >= max) {
		import std.stdio;
		writeln("********************   drawHistogram min >= max\r");
		return ;
	}
	d.set_line_width(line_width);

//d.set_line_width(2);
//d.set_color(1,0,0);

	double bin_width = (max-min)/bins.length;

	// find the starting index of the visible part of the histogram
	double xhist = min;
	import std.math;
	double x_start = t[0].exp(t[0].min);//logscale?exp(t[0].min):(t[0].min);
	uint idx_start = 0;
	double index = ((x_start-min)/bin_width);
	if (index < 0) index = 0;
	idx_start = cast(uint)index;
	if (idx_start >= bins.length) return;
	xhist = min+bin_width*idx_start;
	double x1,x2, y1,y2;
	x1 = t[0].world2canvas(t[0].log(xhist));
	y1 = t[1].world2canvas(t[1].log(bins[idx_start]));
	double y0 = t[1].world2canvas(t[1].log(0));
	// draw horizontal part
	xhist += bin_width;
	x2 = t[0].world2canvas(t[0].log(xhist));
	if (y1 !is double.init) {
		if (filled) { d.rectangle(x1,y0,x2+1,y1); }
		else 		{ d.horizontal_line(y1, x1, x2); }
	}
	import std.stdio;
	//int color =1;
	//d.set_color(color,0,0);
	long mipmap_idx = idx_start;
	long mipmap_level = 0;
	// Whether we ever switch into mipmap rendering below -- if so, the filled rectangles
	// accumulated up to that point are flushed there (see the "need to switch to mipmap" branch);
	// otherwise they are flushed once at the end instead, see the bottom of this function.
	bool switched_to_mipmap = false;
	outer: foreach(bin_idx, bin; bins[idx_start+1..$])
	{
		//import std.stdio; writeln("outer");
		// draw vertical part
		y2 = t[1].world2canvas(t[1].log(bin));
		import std.algorithm;
		double y1d=y1, y2d=y2;
		if (y2d<y1d) swap(y1d,y2d);
		if (y1 !is double.init && y2 !is double.init && !filled) d.vertical_line(x2, y1d-0.5*d.get_line_width, y2d+0.5*d.get_line_width);
		y1 = y2;

		// draw horizontal part of next bin
		x1 = x2;
		xhist += bin_width;
		mipmap_idx += 1;
		x2 = t[0].world2canvas(t[0].log(xhist));
		if (y2 !is double.init) {
			if (filled) { d.rectangle(x1,y0,x2+1,y2); }
			else        { d.horizontal_line(y2, x1, x2); }
		}
		if (x2-x1 < d.get_line_width) { // need to switch to mipmap
			// flush the filled rectangles accumulated so far (one fill() instead of one per bin)
			// before any stroke() below -- stroke()ing them instead of filling would be wrong,
			// and leaving them pending would mix them into the mipmap's stroked line geometry.
			if (filled) d.fill();
			switched_to_mipmap = true;
			mipmap_level  = 0;

			for (;;) {
				inner: for (;;) {
					if (mipmap_level >= mipmap.length)             break outer;
					if (mipmap_idx >= mipmap[cast(uint)mipmap_level].length) break outer;		
					x1 = t[0].world2canvas(t[0].log(xhist));
					x2 = t[0].world2canvas(t[0].log(xhist+bin_width));
					if ((x2-x1 > d.get_line_width/2 ) || mipmap_level+1 == mipmap.length) {
						break inner;
					}
					mipmap_idx   /= 2;
					mipmap_level += 1;
					bin_width    *= 2;
					d.stroke();
				}
				double vmin = t[1].log(mipmap[cast(uint)mipmap_level][cast(uint)mipmap_idx].min);
				double vmax = t[1].log(mipmap[cast(uint)mipmap_level][cast(uint)mipmap_idx].max);
				y1 = t[1].world2canvas(vmin);
				y2 = t[1].world2canvas(vmax);

				import std.algorithm;
				if (y2<y1) swap(y1,y2);
				if (y1 !is double.init && y2 !is double.init) {
					if (filled) {
						     if (y0>y2) d.vertical_line(x1,y0,y1);
						else if (y0<y1) d.vertical_line(x1,y2,y0);
						else            d.vertical_line(x1,y2,y1);
					} else {
						d.vertical_line(x1, y1-0.5*d.get_line_width, y2+0.5*d.get_line_width);
					}
				}

				xhist += bin_width;
				mipmap_idx += 1;
				if (t[0].log(xhist) > t[0].max) break outer;

			}

			break outer;
		}

		if (t[0].log(xhist) > t[0].max) break;
	}

	// mipmap was never reached (the whole visible range stayed in full-bin mode) -- flush the
	// filled rectangles accumulated above in one call, same as the "switch to mipmap" branch does.
	if (filled && !switched_to_mipmap) d.fill();
	d.stroke();

}



//////////////////////////////////////////////////
// Visualizer for 2D Histograms
//////////////////////////////////////////////////
class Hist2Visualizer : Visualizer 
{
public:

	//import cairo.Pattern, gdk.Cairo;
	@trusted this(Visualizer old, ulong itemversion, BackendInterface d,/*ulong colorIdx,*/ double[] data, 
		ulong width, ulong height, 
		double left, double right, double bottom, double top,
		string xlabel = null, string ylabel = null, string zlabel = null)
	{
		auto old_hist2 = cast(Hist2Visualizer)old;
		import std.stdio;
		ulong dim;
		super(itemversion, dim=2);
		// recycle the memory if it has the same length
		if (old_hist2 !is null && data.length == old_hist2._bin_data.length) {
			_bin_data = old_hist2._bin_data;
			_bin_data[] = data[];
		} else {
			_bin_data = data.dup;
		}
		_bins_x   = width;
		_bins_y   = height;
		_left     = left;
		_right    = right;
		_bottom   = bottom;
		_top      = top;
		_xlabel   = xlabel;
		_ylabel   = ylabel;
		_zlabel   = zlabel;
		backend = d;

		//getZminZmaxInLeftRightBottomTop(_zmin, _zmax, _left,_right, _bottom, _top, )
		import std.algorithm;
		auto valid_bins = _bin_data.filter!(x => x !is double.init);
		if (valid_bins.empty) {
			_zmin = 0;
			_zmax = 1;
		} else {
			_zmin = valid_bins.minElement;
			_zmax = valid_bins.maxElement;
		}
		//import std.stdio;
		//writeln(_bin_data);
		//writeln(_zmin, " <<< ", _zmax);
		if (old_hist2 !is null && data.length == old_hist2._bin_data.length) {
			bitmap_handle = old_hist2.bitmap_handle;
			old_hist2.bitmap_handle = 0;
			bitmap_handle_log = old_hist2.bitmap_handle_log;
			old_hist2.bitmap_handle_log = 0;
			_palette = old_hist2._palette; // carry over the window's palette choice across a data update
		} else {
			bitmap_handle          = d.create_bitmap(cast(int)_bins_x*2, cast(int)_bins_y*2);
			bitmap_handle_log      = d.create_bitmap(cast(int)_bins_x*2, cast(int)_bins_y*2);

		}
		uint[] bitmap_data     = d.access_bitmap_data(bitmap_handle);
		uint[] bitmap_data_log = d.access_bitmap_data(bitmap_handle_log);
		//assert(bitmap_data.length == _bin_data.length);
		generate_rgb_data(_bin_data, _bins_x, _bins_y, _zmin, _zmax, _bins_x*2, bitmap_data, bitmap_data_log);
		d.access_bitmap_done(bitmap_handle);
		d.access_bitmap_done(bitmap_handle_log);

		// find filled range
		foreach(ulong y; 0.._bins_y) { // employ a bit of parallelism here. A ~ 1.7x speed improvement was measured on an i7 4770
			foreach(ulong x; 0.._bins_x) {
				ulong idx = y*_bins_x+x;
				auto bin = data[cast(uint)idx];
				double xpos = _left   + x*(_right -_left)/_bins_x;
				double ypos = _bottom + y*(_top-_bottom )/_bins_y;
				if (bin !is double.init) {// && bin>0) {
					if (x_min is double.init || xpos < x_min) x_min = xpos;
					if (x_max is double.init || xpos > x_max) x_max = xpos;
					if (y_min is double.init || ypos < y_min) y_min = ypos;
					if (y_max is double.init || ypos > y_max) y_max = ypos;
				}
			}
		}
		if (x_min !is double.init && x_max !is double.init && y_min !is double.init && y_max !is double.init) {
			x_max += (right-left)/_bins_x; // include the full width of the last filled bin
			y_max += (top-bottom)/_bins_y;
			// no further margin added here -- margin, when enabled, is applied uniformly in
			// fit_content_x()/fit_content_y() (see CanvasProperties.margin_enabled),
			// independent of zoom mode.
		} else {
			x_min = left;
			x_max = right;
			y_min = bottom;
			y_max = top;
		}

	}
	~this() {
		if (bitmap_handle)     backend.destroy_bitmap(bitmap_handle);
		if (bitmap_handle_log) backend.destroy_bitmap(bitmap_handle_log);
	}

	// called by draw_content() (see graphics.d) with the displaying window's selected palette
	// before each draw() -- note this is set per-window, not per-item, same as Hist1Visualizer.
	// set_line_color(). A no-op when the palette hasn't actually changed, since regenerating the
	// whole cached bitmap is comparatively expensive and would otherwise happen on every redraw.
	void set_palette(Palette p) {
		if (p == _palette) return;
		_palette = p;
		uint[] bitmap_data     = backend.access_bitmap_data(bitmap_handle);
		uint[] bitmap_data_log = backend.access_bitmap_data(bitmap_handle_log);
		generate_rgb_data(_bin_data, _bins_x, _bins_y, _zmin, _zmax, _bins_x*2, bitmap_data, bitmap_data_log);
		backend.access_bitmap_done(bitmap_handle);
		backend.access_bitmap_done(bitmap_handle_log);
	}

	double gen_color(in double height, in Transform[3] t) const {
		import std.algorithm;
		if (t[2].min == t[2].max) return 0.5;
		double h = height;//.clamp(t.getZmin(), t.getZmax());
		if (t[2].logscale) {
			import std.math;
			//import std.stdio; writeln(log(h), "/", t.getZmax());
			return std.math.log(h)/t[2].max;
		}
		return (h-t[2].min)/(t[2].max-t[2].min);
	}

	@safe static void get_rgb(double c, out uint rgb) {
		// grayscale
		//uint i = cast(uint)(255*c);
		//rgb = 0xff000000 | (i<<16) | (i<<8) | (i<<0);

		// bluish color
		rgb = 0xff000000;
		if (c>1.0) c = 1.0;
		if (c<0.0) c = 0.0;
		c *= 3;
		if (c < 1.0) { // back to blue
			rgb |= cast(uint)(0xff*c);
			return;
		}
		rgb = 0xff0000ff;
		if (c < 2.0)  { // blue to lightblue
			c -= 1.0; 
			rgb |=  (cast(uint)(0x0000ff00*c) & 0x0000ff00) ; 
			return;
		}
		rgb = 0xff00ffff; // lightblue to white
		c -= 2.0;
		rgb |= cast(uint)(0xff*c)<<16;
	}

	@trusted
	void generate_rgb_data(in double[] data, ulong width, ulong height, 
		                   double zmin, double zmax,
		                   ulong stride, uint[] rgb_data, uint[] log_rgb_data) const
	{
		import std.stdio;
		//writeln("gererating rgb data: ", zmin, " ", zmax);
		import std.math;
		import std.parallelism;
		import std.range;
		foreach(ulong y; iota(0,height).parallel) { // employ a bit of parallelism here. A ~ 1.7x speed improvement was measured on an i7 4770
			foreach(ulong x; 0..width) {
				ulong idx = y*width+x;
				auto bin = data[cast(uint)idx];
				auto rgb_data_idx = (y)*stride + x;
				if (bin !is double.init) {// && bin>0) {
					import color;
					color.get_rgb((bin-zmin)/(zmax-zmin), _palette, rgb_data[cast(uint)rgb_data_idx]);
					if (bin > 0) {
						color.get_rgb((log(bin)-zmin)/(zmax-zmin), _palette, log_rgb_data[cast(uint)rgb_data_idx]);
					} else {
						log_rgb_data[cast(uint)rgb_data_idx] = 0x00000000;
					}
				} else {
					rgb_data[cast(uint)rgb_data_idx]     = 0x00000000;
					log_rgb_data[cast(uint)rgb_data_idx] = 0x00000000;
				}
			}
			int  old_xoffset = 0;
			auto xoffset = cast(int)width;
			int  xdepth  = 2;
			while(cast(int)width/xdepth) {
				ulong deltaxoffset = cast(int)width/xdepth;
				foreach(ulong x; 0..deltaxoffset) {
					auto rgb_data_idx = (y)*stride + (xoffset+x);
					auto source1_idx  = (y)*stride + (old_xoffset+x*2);
					auto source2_idx  = (y)*stride + (old_xoffset+x*2+1);

					*cast(uint*)&log_rgb_data[cast(uint)rgb_data_idx] = ((0xfefefefeL & log_rgb_data[cast(uint)source1_idx])+
					                                                     (0xfefefefeL & log_rgb_data[cast(uint)source2_idx]))>>1;
					*cast(uint*)&rgb_data[cast(uint)rgb_data_idx]     = ((0xfefefefeL & rgb_data[cast(uint)source1_idx])+
					                                                     (0xfefefefeL & rgb_data[cast(uint)source2_idx]))>>1;

				}
				old_xoffset = xoffset;
				xoffset += deltaxoffset;
				xdepth *= 2;
			}
		} 
		int  old_yoffset = 0;
		auto yoffset = cast(int)height;
		int  ydepth  = 2; // 1 refers to the original pixel buffer, 2 is the first mipmap, 3 is the second mipmap, and so on ...
		while(cast(int)height/ydepth) {
			ulong deltayoffset = cast(int)height/ydepth;
			foreach(ulong y; iota(0,deltayoffset).parallel) { // employ a bit of parallelism here. A ~ 1.7x speed improvement was measured on an i7 4770
				foreach(ulong x; 0..width) {
					ulong idx = y*width+x;
					auto rgb_data_idx = (yoffset    +y    )*stride + (x);
					auto source1_idx  = (old_yoffset+y*2  )*stride + (x);
					auto source2_idx  = (old_yoffset+y*2+1)*stride + (x);

					*cast(uint*)&log_rgb_data[cast(uint)rgb_data_idx] = ((0xfefefefeL & log_rgb_data[cast(uint)source1_idx])+
					                                                     (0xfefefefeL & log_rgb_data[cast(uint)source2_idx]))>>1;
					*cast(uint*)&rgb_data[cast(uint)rgb_data_idx]     = ((0xfefefefeL & rgb_data[cast(uint)source1_idx])+
					                                                     (0xfefefefeL & rgb_data[cast(uint)source2_idx]))>>1;
				}
				int  old_xoffset = 0;
				auto xoffset = cast(int)width;
				int  xdepth  = 2;
				while(cast(int)width/xdepth) {
					ulong deltaxoffset = cast(int)width/xdepth;
					foreach(ulong x; 0..deltaxoffset) {
						// Source from THIS row's own already-y-reduced data (written just above,
						// at row yoffset+y, full width) and average adjacent x-pairs from it --
						// exactly the same x-chain pattern the pure-x mipmap loop above uses on
						// raw rows. This is a true 4-pixel box average via two 2-pixel averages
						// (y-pair, then x-pair of the result), not a 2-pixel diagonal sample.
						//
						// The previous version sampled one TOP-LEFT and one BOTTOM-RIGHT corner
						// of each 2x2 source block directly ((old_yoffset+y*2, old_xoffset+x*2)
						// and (old_yoffset+y*2+1, old_xoffset+x*2+1)), silently ignoring the
						// TOP-RIGHT/BOTTOM-LEFT corners entirely. A single-pixel-wide anti-
						// diagonal line (populating exactly those two ignored corners) vanished
						// completely in this "diagonal" (both x and y reduced) mipmap level,
						// while a main-diagonal line (TL/BR) happened to survive -- matching the
						// reported "every 2nd mipmap is fine" symptom exactly.
						auto rgb_data_idx = (yoffset+y)*stride + (xoffset+x);
						auto source1_idx  = (yoffset+y)*stride + (old_xoffset+x*2);
						auto source2_idx  = (yoffset+y)*stride + (old_xoffset+x*2+1);

						*cast(uint*)&log_rgb_data[cast(uint)rgb_data_idx] = ((0xfefefefeL & log_rgb_data[cast(uint)source1_idx])+
						                                                     (0xfefefefeL & log_rgb_data[cast(uint)source2_idx]))>>1;
						*cast(uint*)&rgb_data[cast(uint)rgb_data_idx]     = ((0xfefefefeL & rgb_data[cast(uint)source1_idx])+
						                                                     (0xfefefefeL & rgb_data[cast(uint)source2_idx]))>>1;
					}
					old_xoffset = xoffset;
					xoffset += deltaxoffset;
					xdepth *= 2;
				}
			}
			old_yoffset = yoffset;
			yoffset += deltayoffset;
			ydepth *= 2;
		}
	}

	//import draw : Draw, Transform;
	import graphics, transform;

	override @trusted void draw(BackendInterface d, in Transform[3] t, bool modified)  {

		ulong handle = bitmap_handle;
		if (t[2].logscale) {
			handle = bitmap_handle_log;
		}
		//auto pixel_width = t.get_pixel_width();
		//auto pixel_height = t.get_pixel_height();
		//auto xmipmap_pos = 1;
		//auto ymipmap_pos = 1;
		//int rectangle_xoffset = 0;
		//int rectangle_yoffset = 0;
		//auto rectangle_width  = cast(int)_bins_x;
		//auto rectangle_height = cast(int)_bins_y;
		//while (rectangle_width>32 && pixel_width  > getBinWidth()*xmipmap_pos) {
		//	xmipmap_pos*=2;
		//	rectangle_xoffset += rectangle_width;
		//	rectangle_width /= 2;
		//}
		//while (rectangle_height>32 && pixel_height > getBinHeight()*ymipmap_pos) {
		//	ymipmap_pos*=2;
		//	rectangle_yoffset += rectangle_height;
		//	rectangle_height /= 2;
		//}

		if (t[2].min != _zmin || t[2].max() != _zmax) {
			_zmin=t[2].min;
			_zmax=t[2].max;
			uint[] bitmap_data     = d.access_bitmap_data(bitmap_handle);
			uint[] bitmap_data_log = d.access_bitmap_data(bitmap_handle_log);
			//assert(bitmap_data.length == _bin_data.length);
			generate_rgb_data(_bin_data, _bins_x, _bins_y, _zmin, _zmax, _bins_x*2, bitmap_data, bitmap_data_log);
			d.access_bitmap_done(bitmap_handle);
			d.access_bitmap_done(bitmap_handle_log);
		}

		double h_l = t[0].log(_left);
		double h_r = t[0].log(_right);
		double h_b = t[1].log(_bottom);
		double h_t = t[1].log(_top);

		int Nx = 1;
		int Ny = 1;
		if (t[0].logscale) Nx = 30;
		if (t[1].logscale) Ny = 30;
		if (t[0].logscale && t[1].logscale) {Nx = 20; Ny = 20;}

		// more advanced tiling (linear sizing of tiles in canvas space)
		foreach (ix; 0..Nx) {
			foreach (iy; 0..Ny) {
				double sx1 = 0+_bins_x*(ix+0.0)/Nx;
				double sy1 = 0+_bins_y*(iy+0.0)/Ny;
				double sx2 = 0+_bins_x*(ix+1.0)/Nx;
				double sy2 = 0+_bins_y*(iy+1.0)/Ny;
				double sw = sx2-sx1;//1.0*_bins_x/Nx;
				double sh = sy2-sy1;//1.0*_bins_y/Ny;

				double t_x1 = h_l+(h_r-h_l)*(ix+0.0)/Nx;
				double t_y1 = h_b+(h_t-h_b)*(iy+0.0)/Ny;
				double t_x2 = h_l+(h_r-h_l)*(ix+1.0)/Nx;
				double t_y2 = h_b+(h_t-h_b)*(iy+1.0)/Ny;
				double t_w = t_x2-t_x1;//(h_r-h_l)/Nx;
				double t_h = t_y2-t_y1;//(h_t-h_b)/Ny;

				double e_x1 = t[0].exp(t_x1);
				double e_y1 = t[1].exp(t_y1);
				double e_x2 = t[0].exp(t_x2);
				double e_y2 = t[1].exp(t_y2);

				double iix1 = (e_x1-_left  )*Nx/(_right-_left);
				double iiy1 = (e_y1-_bottom)*Ny/(_top-_bottom);
				double iix2 = (e_x2-_left  )*Nx/(_right-_left);
				double iiy2 = (e_y2-_bottom)*Ny/(_top-_bottom);

				double _sx1 = 0+_bins_x*(iix1)/Nx;
				double _sy1 = 0+_bins_y*(iiy1)/Ny;
				double _sx2 = 0+_bins_x*(iix2)/Nx;
				double _sy2 = 0+_bins_y*(iiy2)/Ny;
				double _sw  = _sx2-_sx1;
				double _sh  = _sy2-_sy1;

				double dx = t[0].world2canvas(t_x1);
				double dy = t[1].world2canvas(t_y1);
				double dw = t[0].world2canvas_delta(t_w);
				double dh = t[1].world2canvas_delta(t_h);

				// choose the correct mipmap
				double abs(double x) {return x<0?-x:x;}
				ulong binsx = _bins_x;
				ulong originx = 0;
				while (abs(_sw) > abs(dw)) {
					if (binsx <= 32) break;
					double delta = _sx1 - originx;
					originx += binsx;
					_sx1 = originx + delta/2.0;
					_sw /= 2.0;
					binsx /= 2;
				}
				ulong binsy = _bins_y;
				ulong originy = 0;
				while (abs(_sh) > abs(dh)) {
					if (binsy <= 32) break;
					double delta = _sy1 - originy;
					originy += binsy;
					_sy1 = originy + delta/2.0;
					_sh /= 2.0;
					binsy /= 2;
				}

				if (t[0].logscale) dw+=0.5; // to avoid small visible gaps between the tiles
				if (t[1].logscale) dh-=0.5; // to avoid small visible gaps between the tiles

				d.draw_bitmap(handle, _sx1,_sy1,_sw,_sh, dx,dy,dw,dh);

				//d.set_line_width(1);
				//d.set_color(1,0,0);
				//d.rectangle(dx,dy,dx+dw,dy+dh);
				//d.stroke();
			}
		}
		d.set_line_width(1);
		d.set_color(1,0,0);
		d.rectangle(t[0].world2canvas(t[0].log(_left)),
			        t[1].world2canvas(t[1].log(_bottom)), 
			        t[0].world2canvas(t[0].log(_right)),
			        t[1].world2canvas(t[1].log(_top)));
		d.stroke();


		//// in order to approximate correct log scaling, the bitmap is separated into tiles
		//int Nx = 1;
		//int Ny = 1;
		//if (t._logx) Nx = 30;
		//if (t._logy) Ny = 30;
		//if (t._logx && t._logy) {Nx = 20; Ny = 20;}
		//foreach (ix; 0..Nx) {
		//	foreach (iy; 0..Ny) {
		//		auto sx = rectangle_xoffset+rectangle_width*ix/Nx;
		//		auto sy = rectangle_yoffset+rectangle_height*iy/Ny;
		//		auto sw = rectangle_width/Nx;
		//		auto sh = rectangle_height/Ny;
		//		auto dx = t.transform_world2canvas_x(t.log_x(_left+(_right-_left)*ix/Nx));
		//		auto dy = t.transform_world2canvas_y(t.log_y(_bottom+(_top-_bottom)*iy/Ny));
		//		auto dw = t.transform_world2canvas_x(t.log_x(_left+(_right-_left)*(ix+1)/Nx))-t.transform_world2canvas_x(t.log_x(_left+(_right-_left)*(ix)/Nx));
		//		auto dh = t.transform_world2canvas_y(t.log_y(_bottom+(_top-_bottom)*(iy+1)/Ny))-t.transform_world2canvas_y(t.log_y(_bottom+(_top-_bottom)*(iy)/Ny));
		//		d.draw_bitmap(handle, sx,sy,sw,sh, dx,dy,dw,dh);
		//	}
		//}


		//d.draw_bitmap(handle,
		//	rectangle_xoffset,rectangle_yoffset,rectangle_width,rectangle_height,
		//	t.transform_world2canvas_x(t.log_x(_left)), t.transform_world2canvas_y(t.log_y(_bottom)),
		//	t.transform_world2canvas_x(t.log_x(_right))-t.transform_world2canvas_x(t.log_x(_left)), 
		//	t.transform_world2canvas_y(t.log_y(_top))-t.transform_world2canvas_y(t.log_y(_bottom))
		//);

		//double bw = getBinWidth();
		//double bh = getBinHeight();
		//foreach(idx, bin; _bin_data) {
		//	if (bin is double.init) continue;
		//	auto x_idx = idx%_bins_x;
		//	auto y_idx = idx/_bins_x;
		//	double x1 = _left+bw*x_idx;
		//	double y1 = _bottom+bh*y_idx;
		//	double x2 = x1+bw;
		//	double y2 = y1+bh;
		//	x1 = t.transform_world2canvas_x(t.log_x(x1));
		//	x2 = t.transform_world2canvas_x(t.log_x(x2));
		//	y1 = t.transform_world2canvas_y(t.log_y(y1));
		//	y2 = t.transform_world2canvas_y(t.log_y(y2));
		//	import std.algorithm;
		//	auto c = (1.0-gen_color(bin,t));//.clamp(0.0,1.0);
		//	d.set_color(c,c,c);
		//	d.rectangle(x1-0.2,y1+0.2, x2+0.2,y2-0.2);
		//	d.fill();
		//}


	}

	override string getXlabel() {
		return _xlabel;
	}
	override string getYlabel() {
		return _ylabel;
	}

	double getBinWidth() const
	{
		return (_right - _left) / _bins_x;
	}
	double getBinHeight() const
	{
		return (_top - _bottom) / _bins_y;
	}
	double getWidth() const
	{
		return _right-_left;
	}
	double getHeight() const
	{
		return _top-_bottom;
	}
	override double getValue(double x, double y) {
		auto x_idx = ((x-_left)*_bins_x/(_right-_left));
		//writeln("x_idx=",x_idx);
		auto y_idx = ((y-_bottom)*_bins_y/(_top-_bottom));
		//writeln("y_idx=",y_idx, " ", _bottom, " ", _top);
		auto idx = cast(int)y_idx*_bins_x+cast(int)x_idx;
		//writeln("idx=",idx);
		if (x_idx < 0 || x_idx >= _bins_x) {
			return double.init;
		}
		if (y_idx < 0 || y_idx >= _bins_y) {
			return double.init;
		}
		if (idx >= 0 && idx < _bin_data.length) {
			return _bin_data[cast(uint)idx];
		}
		return double.init;
	}
	override bool get_leftright(out double[2] lr, in Transform[3] t, bool zoom = false) {
		if (zoom) {
			if (x_min is double.init || x_max is double.init) return get_leftright(lr,t,false);
			if (t[0].logscale && x_min <= 0 && x_max <= 0) return false;
			if (x_min == x_max)                      return false;
			lr[0] = t[0].log(x_min, getBinWidth()/2.0);
			lr[1] = t[0].log(x_max);
			return true;
		} else {
			if (t[0].logscale && _left <= 0 && _right <= 0) return false;
			if (_left == _right)                      return false;
			lr[0] = t[0].log(_left, getBinWidth()/2.0);
			lr[1] = t[0].log(_right);
			return true;
		}
	}
	override bool get_bottomtop_in_leftright(out double[2] bt, in double[2] lr, in Transform[3] t, bool zoom = false) {
		import std.stdio;
		if (_bin_data is null) {
			return false;
		}
		if (_bin_data.length == 0) {
			return false;
		}
		if (_bottom is double.init || _top   is double.init || 
			_left   is double.init || _right is double.init) {
			return false;
		}
		if (t[1].logscale && _bottom <= 0 && _top <= 0) {
			return false;
		}
		if (_bottom == _top) {
			return false;
		}
		if (zoom && y_min !is double.init && y_max !is double.init) {
			bt[0] = t[1].log(y_min, getBinHeight()/2.0); // set the default_zero to half the bin size
			bt[1] = t[1].log(y_max);
		} else {
			bt[0] = t[1].log(_bottom, getBinHeight()/2.0); // set the default_zero to half the bin size
			bt[1] = t[1].log(_top);
		}

		return true;
	}

	override bool get_zminmax_in_leftright_bottomtop(out double[2] minmax, 
	                                                  in double[2] lr, in double[2] bt, in Transform[3] t) 
	{
		import std.stdio;
		if (_bin_data is null) {
			return false;
		}
		if (_bin_data.length == 0) {
			return false;
		}
		if (_bottom is double.init || _top is double.init || 
			_left is double.init   || _right is double.init) {
			return false;
		}

		import std.math;
		double left  = t[0].exp(lr[0]);
		double right = t[0].exp(lr[1]);
		double bottom = t[1].exp(bt[0]);
		double top    = t[1].exp(bt[1]);
		// transform into bin numbers
		left = (left-_left)/getBinWidth();
		right = (right-_left)/getBinWidth();
		bottom = (bottom-_bottom)/getBinHeight();
		top = (top-_bottom)/getBinHeight();

		import std.algorithm, std.stdio;
		double minimum, maximum;
		double minimum_larger0 = 0.0;
		bool initialize = true;
		int leftbin   = cast(int)(max(left,0));
		int rightbin  = cast(int)(min(right,_bins_x));
		int bottombin = cast(int)(max(bottom,0));
		int topbin    = cast(int)(min(top,_bins_y));
		if (leftbin > rightbin) return false;
		if (bottombin > topbin) return false;

		foreach(j ; bottombin..topbin+1) {
			if (j < 0) {
				continue;
			}
			if (j >= _bins_y) {
				break;
			}
			foreach(i ; leftbin..rightbin+1){
				//writeln(i, " ", j );
				if (i < 0) {
					continue;
				}
				if (i >= _bins_x) {
					break;
				}
				import std.algorithm;
				if(!(i >= 0 && i < _bins_x)) { 
					writeln ("getZminZmaxInLeftRightBottomTop() (i >= 0 && i < _bins_x) was violated\r");
				}
				if(!(j >= 0 && j < _bins_y)) { 
					writeln ("getZminZmaxInLeftRightBottomTop() (j >= 0 && j < _bins_y) was violated\r");
				}
				ulong idx = _bins_x*j+i;
				double d = _bin_data[cast(uint)idx];
				if (d !is double.init) {
					if (initialize) {
						minimum = d;
						maximum = d;
						initialize = false;
					}
					minimum = min(minimum, d);
					maximum = max(maximum, d);

					if (d>0.0 && (minimum_larger0 == 0.0 || d < minimum_larger0)) {
						minimum_larger0 = d;
					} 
				}
			}
		}

		if (!initialize) {
			if (minimum is double.init || maximum is double.init) return false;
			if (t[2].logscale && minimum <= 0 && maximum <= 0) return false;
			if (abs(minimum - maximum) < 1e-8) {
				minimum = maximum-0.5;
				maximum = maximum+0.5;
			}

			minmax[0] = t[2].log(minimum, minimum_larger0/2.0);
			minmax[1] = t[2].log(maximum);
			return true;
		}
		return false;

	}


private:
	double[] _bin_data;
	double _left, _right;
	double _bottom, _top;
	double x_min, x_max; // left of x_min  and right of x_max all bins are empty 
	double y_min, y_max; // left of y_min  and right of y_max all bins are empty 

	double _zmin, _zmax;
	ulong _bins_x, _bins_y;



	ulong bitmap_handle;
	ulong bitmap_handle_log;


	string _xlabel, _ylabel, _zlabel;

	int     stride;
	ubyte[] _rgb_data;
	ubyte[] _log_rgb_data;

	BackendInterface backend;

	import color : Palette;
	Palette _palette = Palette.viridis;

	//import cairo.Pattern, gdk.Cairo;
	//Pattern _image_surface_pattern;
	//Pattern _log_image_surface_pattern;

}

