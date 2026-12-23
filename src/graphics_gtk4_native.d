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

@trusted:

import gtk4_import;
import std.string : toStringz;


ulong g_signal_connect(Widget,Callback)(Widget w, const char* signal_name, Callback callback, void* user_data) 
{
	return g_signal_connect_d(cast(void*)w, signal_name, cast(void*)callback, user_data);
}

ulong g_signal_connect_swapped(Widget,Callback)(Widget w, const char* signal_name, Callback callback, void* user_data) 
{
	return g_signal_connect_swapped_d(cast(void*)w, signal_name, cast(void*)callback, user_data);
}

ulong g_signal_connect_after(Widget,Callback)(Widget w, const char* signal_name, Callback callback, void* user_data) 
{
	return g_signal_connect_after_d(cast(void*)w, signal_name, cast(void*)callback, user_data);
}




import graphics;



class Gtk4NativeGui : Gui, ElderWindowOwner {

	static GtkApplication* application  = null;
	static GApplication*   gapplication = null;

	static MainWindow[string] main_windows;

	static string[] removed;

	extern(C)
	static gboolean 
	timeout_callback(gpointer user_data) 
	{
		auto self = cast(Gtk4NativeGui)user_data;

		import fairy;
		if(!fairy.running) g_application_quit(gapplication);

		if (fairy.iterate(0)) {
			import std.stdio;
			stdout.write("fairy> ");
			stdout.flush();
		}
		static refresh_count = 0;
		++refresh_count;
		foreach(name, window; self.main_windows) {
			import ui;
			if ((!window.canvas.fastrefresh && window.canvas.autorefresh && !(refresh_count%50)) ||
				(window.canvas.fastrefresh && window.canvas.autorefresh && !(refresh_count%10)) ||
				(window.canvas.fastrefresh && !window.canvas.autorefresh) ) {
				if (window.plot_widget.cairo_backend.painter.content_changed()) {
					winrefresh(window.name);
				}
			}
		}
		return true; // continue

	}

	extern(C) static gboolean remove_callback(gpointer user_data) 
	{
		//import std.stdio;
		//writeln("removing ", Gtk4NativeGui.removed);
		auto self = cast(Gtk4NativeGui)user_data;
		import ui;
		foreach(rm_item; Gtk4NativeGui.removed) {
			ui.rm(rm_item);
		}
		Gtk4NativeGui.removed.length = 0;
		return false; // don't continue
	}

	extern(C) static gboolean update_callback(gpointer user_data) 
	{
		MainWindow main_window = cast(MainWindow)user_data;
		main_window.update_from_canvas();
		return false; // don't continue
	}
	override void update_session() {
		//import fairy;
		//foreach(window_name, ref window; GtkGui.main_windows) window.header_bar.setTitle("fairy - " ~ fairy.session.name ~ " - " ~ window_name);
	}
	override void add_window(string name, ref CanvasProperties canvas) {
		main_windows[name] = new MainWindow(name, &canvas, application);
		main_windows[name].item_view.refresh_string_list();
	}
	override void close_window(string name) {
		if (name in main_windows) {
			// root_node is one Tree shared by every window's own item_view
			// (see MyItemView.find_ancestors_to_refresh()'s own comment) -
			// grab a reference to it before this might be the last window,
			// so it can still be reset below even with main_windows then
			// empty.
			auto root_node = main_windows[name].item_view.root_node;
			main_windows[name].close();
			main_windows.remove(name);
			// session.close() (ui.d's session_close()) removes every
			// window before removing every item, so by the time it calls
			// remove_item() per item, main_windows is already empty and
			// add_item()/remove_item() (above) have nothing to refresh -
			// correctly, since there's no view left to update - but that
			// also means root_node itself is never actually cleared node
			// by node. Since root_node is the one object every future
			// session's windows will also share (not a fresh one per
			// session - see the comment above), explicitly reset it here,
			// the one place that reliably knows "this session's very last
			// window is gone", or the next session's windows would start
			// out showing this session's items still mixed in.
			if (main_windows.length == 0) root_node.children = null;
		}
	}
	override void redraw_window(string name) {
		//import std.stdio;
		//writeln("redraw window ", name);
		gtk_widget_queue_draw(cast(GtkWidget*)main_windows[name].plot_widget.drawing_area);
	}
	override void save_window(string name) { // copy window properties to canvas
		//import std.stdio;
		//writeln("save_window");
		auto window = name in main_windows;
		if (window !is null) {
			int x,y,w,h;
			if (get_window_position_and_size(window.window, &x, &y, &w, &h)) {
				//writeln(" x y w h = ", x, " ", y, " ", w, " ", h);
				window.canvas.width  = w;
				window.canvas.height = h;
				window.canvas.xpos   = x;
				window.canvas.ypos   = y;
				int width, height;
				_cairo_rectangle_int allocation;
				gtk_widget_get_allocation(cast(GtkWidget*)window.window, &allocation);
				window.canvas.width = allocation.width;
				window.canvas.height = allocation.height;
				import std.stdio;
				//writeln("save worked");
			} else {
				import std.stdio;
				//writeln("not worked");
				int width, height;
				_cairo_rectangle_int allocation;
				gtk_widget_get_allocation(cast(GtkWidget*)window.window, &allocation);
				window.canvas.width  = allocation.width;
				window.canvas.height = allocation.height;
			}
			window.canvas.gui_paned_value = gtk_paned_get_position(window.paned);
		}
	}
	override void remove_item(string name) {
		if (main_windows.length == 0) return;
		// root_node is one Tree shared by every window's own item_view (see
		// MyItemView.find_ancestors_to_refresh()'s own comment) - remove it
		// and compute which ancestors need refreshing exactly once here,
		// not inside each window's own removeItem(), which would see the
		// already-pruned tree left behind by whichever window ran first
		// and wrongly stop its own walk-up short.
		auto root_node = main_windows.values[0].item_view.root_node;
		root_node.remove(name);
		auto ancestors_to_refresh = MyItemView.find_ancestors_to_refresh(root_node, name);
		foreach(window; main_windows) {
			foreach(a; ancestors_to_refresh) window.item_view.pending_parent_refreshes[a] = true;
			window.item_view.removeItem(name);
		}
	}
	override void reset_item(string name) {
		foreach(window; main_windows) {
			window.plot_widget.cairo_backend.painter.reset_item_names ~= name;
		}
	}
	override void add_item(string name) {
		if (main_windows.length == 0) return;
		// See remove_item()'s own comment: root_node is shared, so the
		// walk-up must happen once, before growing it, not inside each
		// window's own addItem().
		auto root_node = main_windows.values[0].item_view.root_node;
		auto ancestors_to_refresh = MyItemView.find_ancestors_to_refresh(root_node, name);
		root_node.add(name);
		foreach(window; main_windows) {
			foreach(a; ancestors_to_refresh) window.item_view.pending_parent_refreshes[a] = true;
			window.item_view.addItem(name, null);
		}
	}
	override void update_from_canvas(string name) {
		if (name in main_windows) {
			//main_windows[name].item_view.refresh_string_list();
			main_windows[name].update_from_canvas();
		}

	}

	// ElderWindowOwner - graphics.d's own doc comment on that interface
	// has the full "why": ui.d's session_close()/session_open() call
	// these via a runtime cast, so the elder control window's own
	// on-screen position tracks the currently loaded .session file the
	// same way an ordinary canvas window's own position already does.
	override void save_and_close_elder_window() {
		version(elder) {
			ElderWindow.save_and_close();
		}
	}
	override void open_elder_window_if_needed() {
		version(elder) {
			import elder_support;
			if (elder_support.state.winopen) ElderWindow.open_or_present(application);
		}
	}

	override void loop() {
		// setup the application instance only if it is not already running
		if (application !is null) {
			import std.stdio;
			throw new Exception("Application already running");
			return;
		}

		application = gtk_application_new ("de.risingedge.fairy", G_APPLICATION_NON_UNIQUE);
		scope(exit) g_object_unref (application);

		g_signal_connect!(GtkApplication*)(application, "activate", &activate, cast(gpointer)this);
		g_signal_connect!(GtkApplication*)(application, "shutdown", &shutdown, cast(gpointer)this);

		int argc = 0;
		char* argv = null;
		gapplication = cast(GApplication*)application;
		auto result = g_application_run (gapplication, argc, &argv);
	}

	extern(C) static void activate (GtkApplication *app, gpointer user_data) {
		auto self = cast(Gtk4NativeGui)user_data;
		import fairy;
	 
	 	g_application_hold(cast(GApplication*)app);
		immutable ulong refresh_period_ms = 20;
		g_timeout_add(refresh_period_ms, &timeout_callback, user_data);
		foreach(name, ref canvas; session.windows) {
			self.add_window(name, canvas);
		}

		// Reopen the elder control window if it was open when fairy
		// last closed - same as graphics_gtk.d's own addOnActivate
		// block (its own comment: "uncomment this to create the...
		// window on gui startup if it was open before"), and the
		// exact same check open_elder_window_if_needed() (the
		// ElderWindowOwner override above) makes on a .session
		// load/close - app startup is just the one other place this
		// same "open it if the currently loaded state says so" check
		// needs to happen.
		self.open_elder_window_if_needed();
	}
	extern(C) static void shutdown (GtkApplication *app, gpointer user_data) {
		auto self = cast(Gtk4NativeGui)user_data;
		foreach(name; main_windows.byKey) self.save_window(name);
		version(elder) {
			import elder_support;
			if (ElderWindow.instance !is null) ElderWindow.instance.save_geometry();
		}
		import std.stdio;
		stderr.writeln("Application shutdown");
	}
}

class MainWindow 
{
import graphics;

private:
	GtkApplication*   application;
	CanvasProperties* canvas;

	GtkWindow*    window;
	GtkFrame*     frame;
	GtkBox*       toplevel;
		GtkHeaderBar* header_bar;
		GtkLabel*     header_title;
		GtkPaned*     paned;
	MyItemView    item_view;
	MyPlotWidget  plot_widget;

	GtkButton*      button_menu_open;
	version(elder) {
		GtkButton* button_open_elder;
	}
	GMenu*          menu_top;
	GtkPopoverMenu* menu_popover;
	GSimpleAction*  menu_action_fairy_quit;
	GSimpleAction*  menu_action_window_new;
	GSimpleAction*  menu_action_window_close;
	GSimpleAction*  menu_action_session_open;
	GSimpleAction*  menu_action_session_save;
	GSimpleAction*  menu_action_session_save_as;
	GSimpleAction*  menu_action_open_filehistogram;
	GSimpleAction*  menu_action_open_filemfile;
	GSimpleAction*  menu_action_open_filexydata;
	GSimpleAction*  menu_action_import_histogram;
	GSimpleAction*  menu_action_import_xydata;
	// one parameterized action each for the fontsize/marginx/marginy/color/palette
	// submenus, instead of 27 near-identical GSimpleActions - same pattern as
	// MyItemView's fit_action/project_bg_action/integrate_action.
	GSimpleAction*  menu_action_fontsize;
	GSimpleAction*  menu_action_marginx;
	GSimpleAction*  menu_action_marginy;
	GSimpleAction*  menu_action_color;
	GSimpleAction*  menu_action_palette;
	GSimpleAction*  menu_action_keyboard_shortcuts;
	GSimpleAction*  menu_action_about;

	string[]        fairy_quit_accels;
	const(char*)[]  fairy_quit_accels_;
	string[]        new_window_accels;
	const(char*)[]  new_window_accels_;
	string[]        close_window_accels;
	const(char*)[]  close_window_accels_;
	string[]        open_session_accels;
	const(char*)[]  open_session_accels_;
	string[]        save_session_accels;
	const(char*)[]  save_session_accels_;


	string name; 
	this (string window_name, CanvasProperties* canvas_properties, GtkApplication* app)
	{
		name = window_name;
		application = app;
		canvas      = canvas_properties;



		window      = cast(GtkWindow*)gtk_application_window_new(app);
		gtk_window_set_hide_on_close(window, true);
		g_signal_connect(window, "hide",    &hide_callback,    cast(void*)&name);
		g_signal_connect(window, "realize", &realize_callback, cast(void*)canvas);
		gtk_window_set_default_size(window, canvas.width, canvas.height);
		toplevel    = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
		header_bar  = cast(GtkHeaderBar*)gtk_header_bar_new();
		header_title= cast(GtkLabel*)gtk_label_new(("fairy - " ~ window_name).toStringz);
		frame       = cast(GtkFrame*)gtk_frame_new(null);
		paned       = cast(GtkPaned*)gtk_paned_new(GTK_ORIENTATION_HORIZONTAL);
		item_view   = MyItemView(this);
		plot_widget = MyPlotWidget(name, canvas_properties);

		///////////////////////////////
		// main window menu actions
		///////////////////////////////

		// quit program
		menu_action_fairy_quit = g_simple_action_new("quit_fairy", null);
		static extern(C) void menu_action_fairy_quit_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			ui.quit();
		}
		g_signal_connect(menu_action_fairy_quit, "activate", &menu_action_fairy_quit_activate_callback, null);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_fairy_quit);


		// create new window
		menu_action_window_new = g_simple_action_new("new_window", null);
		static extern(C) void menu_action_window_new_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui, std.conv;
			for (int i = 0; i < 100; ++i) {
				try { ui.win("window"~i.to!string); break; } 
				catch(Exception e) {}
			}
		}
		g_signal_connect(menu_action_window_new, "activate", &menu_action_window_new_activate_callback, null);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_window_new);

		// close window
		menu_action_window_close = g_simple_action_new("close_window", null);
		static extern(C) void menu_action_window_close_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			auto window = cast(MainWindow)user_data;
			ui.close(window.name);
		}
		g_signal_connect(menu_action_window_close, "activate", &menu_action_window_close_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_window_close);

		// open session
		// "open session" must close whatever session is currently running
		// first (session_open() itself refuses otherwise: "running session
		// must be closed first") - graphics_gtk.d's own open_session does
		// exactly this, via session_close() followed by session_open(),
		// delayed slightly (its own comment: "execute the command with a
		// short delay to make sure the dialog window is closed before the
		// action is executed") since both functions tear down and rebuild
		// every window, which shouldn't happen while still inside this
		// dialog's own "response" signal.
		menu_action_session_open = g_simple_action_new("open_session", null);
		static class OpenSessionContext { string pathname; this(string p) { pathname = p; } }
		extern(C) static gboolean open_session_timeout_callback(gpointer user_data) {
			auto ctx = cast(OpenSessionContext)user_data;
			import ui;
			ui.session_close();
			ui.session_open(ctx.pathname);
			return false; // run once
		}
		static extern(C) void on_open_response(GtkDialog* dialog, int response) {
			if (response == GTK_RESPONSE_ACCEPT) {
				auto chooser = cast(GtkFileChooser*)dialog;
				GFile* file = gtk_file_chooser_get_file(chooser);
				import std.conv;
				string pathname = g_file_get_path(file).to!string;
				g_object_unref(file);
				gtk_window_destroy(cast(GtkWindow*)dialog);
				g_timeout_add(100, &open_session_timeout_callback, cast(gpointer)new OpenSessionContext(pathname));
			} else {
				gtk_window_destroy(cast(GtkWindow*)dialog);
			}
		}
		static extern(C) void menu_action_session_open_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			GtkFileChooserAction action = GTK_FILE_CHOOSER_ACTION_OPEN;
			auto window = cast(MainWindow)user_data;
			GtkWidget* dialog = gtk_file_chooser_dialog_new("choose session file", window.window, action,
				                                            "Open", GTK_RESPONSE_ACCEPT,
				                                            null);
			auto chooser = cast(GtkFileChooser*)dialog;
			auto session_filter = cast(GtkFileFilter*)gtk_file_filter_new();
			gtk_file_filter_add_pattern(session_filter, "*.session");
			gtk_file_filter_set_name(session_filter, "*.session");
			gtk_file_chooser_add_filter(chooser, session_filter);

			gtk_window_present(cast(GtkWindow*)dialog);
			g_signal_connect(dialog, "response", &on_open_response, null);
		}
		g_signal_connect(menu_action_session_open, "activate", &menu_action_session_open_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_session_open);

		// save session (write to the already-known session file, no dialog -
		// matching graphics_gtk.d's own plain "save session" entry; the
		// previous behavior here - always prompting for a filename - is now
		// "save session as" below instead)
		menu_action_session_save = g_simple_action_new("save_session", null);
		static extern(C) void menu_action_session_save_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import fairy;
			fairy.session.write_to_file();
		}
		g_signal_connect(menu_action_session_save, "activate", &menu_action_session_save_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_session_save);

		// save session as
		menu_action_session_save_as = g_simple_action_new("save_session_as", null);
		static extern(C) void on_session_save_as_response(GtkDialog* dialog, int response) {
			import std.stdio, std.conv;
			if (response == GTK_RESPONSE_ACCEPT) {
				auto chooser = cast(GtkFileChooser*)dialog;
				GFile* file = gtk_file_chooser_get_file(chooser);
				string pathname = g_file_get_path(file).to!string;
				writeln("on_session_save_as_response: ", pathname);
				import ui;
				ui.session_save(pathname);
				g_object_unref(file);
			}
			gtk_window_destroy(cast(GtkWindow*)dialog);
		}
		static extern(C) void menu_action_session_save_as_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			GtkFileChooserAction action = GTK_FILE_CHOOSER_ACTION_SAVE;
			auto window = cast(MainWindow)user_data;
			GtkWidget* dialog = gtk_file_chooser_dialog_new("choose session name", window.window, action,
				                                            "Save", GTK_RESPONSE_ACCEPT,
				                                            null);

			gtk_window_present(cast(GtkWindow*)dialog);
			g_signal_connect(dialog, "response", &on_session_save_as_response, null);
		}
		g_signal_connect(menu_action_session_save_as, "activate", &menu_action_session_save_as_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_session_save_as);

		// open histogram file / mfile LC histogram / CSV data file, and import
		// histogram / xydata - 5 near-identical multi-select "open" dialogs,
		// each just handing every chosen file to a different ui.* function -
		// see open_multi_file_dialog() below.
		menu_action_open_filehistogram = g_simple_action_new("open_filehistogram", null);
		static extern(C) void menu_action_open_filehistogram_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			open_multi_file_dialog(cast(MainWindow)user_data, "choose histogram file(s)", null, null, &ui.filehistogram);
		}
		g_signal_connect(menu_action_open_filehistogram, "activate", &menu_action_open_filehistogram_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_open_filehistogram);

		menu_action_open_filemfile = g_simple_action_new("open_filemfile", null);
		static extern(C) void menu_action_open_filemfile_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			open_multi_file_dialog(cast(MainWindow)user_data, "choose mfile LC matrix file(s)", null, null, &ui.filemfile);
		}
		g_signal_connect(menu_action_open_filemfile, "activate", &menu_action_open_filemfile_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_open_filemfile);

		menu_action_open_filexydata = g_simple_action_new("open_filexydata", null);
		static extern(C) void menu_action_open_filexydata_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			open_multi_file_dialog(cast(MainWindow)user_data, "choose CSV x,y[,error] file(s)", ["*.csv"], "*.csv", &ui.filexydata);
		}
		g_signal_connect(menu_action_open_filexydata, "activate", &menu_action_open_filexydata_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_open_filexydata);

		menu_action_import_histogram = g_simple_action_new("open_import_histogram", null);
		static extern(C) void menu_action_import_histogram_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			open_multi_file_dialog(cast(MainWindow)user_data, "choose histogram file(s) to import", null, null, &ui.import_histogram);
		}
		g_signal_connect(menu_action_import_histogram, "activate", &menu_action_import_histogram_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_import_histogram);

		menu_action_import_xydata = g_simple_action_new("open_import_xydata", null);
		static extern(C) void menu_action_import_xydata_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			import ui;
			open_multi_file_dialog(cast(MainWindow)user_data, "choose CSV x,y[,error] file(s) to import", ["*.csv"], "*.csv", &ui.import_xydata);
		}
		g_signal_connect(menu_action_import_xydata, "activate", &menu_action_import_xydata_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_import_xydata);

		// canvas fontsize / margin x / margin y / 1D histogram color / 2D
		// histogram palette submenus - one parameterized action each (string
		// target) instead of 27 near-identical GSimpleActions.
		menu_action_fontsize = g_simple_action_new("winfontsize", g_variant_type_new("s"));
		static extern(C) void menu_action_fontsize_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			size_t len; const(char)* cstr = g_variant_get_string(parameter, &len);
			import std.conv; string target = cast(string)(cstr[0..len].idup);
			import ui;
			ui.winfontsize(window.name, target.to!int);
		}
		g_signal_connect(menu_action_fontsize, "activate", &menu_action_fontsize_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_fontsize);

		menu_action_marginx = g_simple_action_new("winmarginx", g_variant_type_new("s"));
		static extern(C) void menu_action_marginx_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			size_t len; const(char)* cstr = g_variant_get_string(parameter, &len);
			import std.conv; string target = cast(string)(cstr[0..len].idup);
			import ui;
			ui.winmarginx(window.name, target.to!double);
		}
		g_signal_connect(menu_action_marginx, "activate", &menu_action_marginx_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_marginx);

		menu_action_marginy = g_simple_action_new("winmarginy", g_variant_type_new("s"));
		static extern(C) void menu_action_marginy_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			size_t len; const(char)* cstr = g_variant_get_string(parameter, &len);
			import std.conv; string target = cast(string)(cstr[0..len].idup);
			import ui;
			ui.winmarginy(window.name, target.to!double);
		}
		g_signal_connect(menu_action_marginy, "activate", &menu_action_marginy_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_marginy);

		menu_action_color = g_simple_action_new("wincolor", g_variant_type_new("s"));
		static extern(C) void menu_action_color_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			size_t len; const(char)* cstr = g_variant_get_string(parameter, &len);
			string target = cast(string)(cstr[0..len].idup);
			import ui;
			ui.wincolor(window.name, target);
		}
		g_signal_connect(menu_action_color, "activate", &menu_action_color_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_color);

		menu_action_palette = g_simple_action_new("winpalette", g_variant_type_new("s"));
		static extern(C) void menu_action_palette_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			size_t len; const(char)* cstr = g_variant_get_string(parameter, &len);
			string target = cast(string)(cstr[0..len].idup);
			import ui;
			ui.winpalette(window.name, target);
		}
		g_signal_connect(menu_action_palette, "activate", &menu_action_palette_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_palette);

		// keyboard shortcuts / about fairy - both singleton windows, same
		// convention as ElderWindow's own open_or_present()
		menu_action_keyboard_shortcuts = g_simple_action_new("show_keyboard_shortcuts", null);
		static extern(C) void menu_action_keyboard_shortcuts_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			KeyboardShortcutWindow.open_or_present(window.application);
		}
		g_signal_connect(menu_action_keyboard_shortcuts, "activate", &menu_action_keyboard_shortcuts_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_keyboard_shortcuts);

		menu_action_about = g_simple_action_new("show_about_window", null);
		static extern(C) void menu_action_about_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			auto window = cast(MainWindow)user_data;
			AboutWindow.open_or_present(window.application);
		}
		g_signal_connect(menu_action_about, "activate", &menu_action_about_activate_callback, cast(void*)this);
		g_action_map_add_action(cast(GActionMap*)window, cast(GAction*)menu_action_about);


		menu_top = cast(GMenu*)g_menu_new();
		g_menu_append(menu_top, "new window",              "win.new_window");
		g_menu_append(menu_top, "close window",            "win.close_window");
		g_menu_append(menu_top, "save session",            "win.save_session");
		g_menu_append(menu_top, "save session as",         "win.save_session_as");
		g_menu_append(menu_top, "open session",            "win.open_session");
		g_menu_append(menu_top, "open histogram file",      "win.open_filehistogram");
		g_menu_append(menu_top, "open mfile LC histogram",  "win.open_filemfile");
		g_menu_append(menu_top, "open CSV data file",       "win.open_filexydata");
		g_menu_append(menu_top, "import histogram",         "win.open_import_histogram");
		g_menu_append(menu_top, "import xydata",            "win.open_import_xydata");

		{
			GMenu* fontsize_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(fontsize_submenu, "10", "win.winfontsize::10");
			g_menu_append(fontsize_submenu, "15", "win.winfontsize::15");
			g_menu_append(fontsize_submenu, "20", "win.winfontsize::20");
			g_menu_append(fontsize_submenu, "25", "win.winfontsize::25");
			g_menu_append(fontsize_submenu, "30", "win.winfontsize::30");
			g_menu_append_submenu(menu_top, "canvas fontsize", cast(GMenuModel*)fontsize_submenu);

			GMenu* marginsize_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(marginsize_submenu, "x: 0%",   "win.winmarginx::0");
			g_menu_append(marginsize_submenu, "x: 10%",  "win.winmarginx::10");
			g_menu_append(marginsize_submenu, "x: 20%",  "win.winmarginx::20");
			g_menu_append(marginsize_submenu, "x: 50%",  "win.winmarginx::50");
			g_menu_append(marginsize_submenu, "x: 100%", "win.winmarginx::100");
			g_menu_append(marginsize_submenu, "y: 0%",   "win.winmarginy::0");
			g_menu_append(marginsize_submenu, "y: 10%",  "win.winmarginy::10");
			g_menu_append(marginsize_submenu, "y: 20%",  "win.winmarginy::20");
			g_menu_append(marginsize_submenu, "y: 50%",  "win.winmarginy::50");
			g_menu_append(marginsize_submenu, "y: 100%", "win.winmarginy::100");
			g_menu_append_submenu(menu_top, "margin size", cast(GMenuModel*)marginsize_submenu);

			GMenu* color_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(color_submenu, "teal",   "win.wincolor::teal");
			g_menu_append(color_submenu, "blue",   "win.wincolor::blue");
			g_menu_append(color_submenu, "red",    "win.wincolor::red");
			g_menu_append(color_submenu, "green",  "win.wincolor::green");
			g_menu_append(color_submenu, "purple", "win.wincolor::purple");
			g_menu_append(color_submenu, "yellow", "win.wincolor::yellow");
			g_menu_append(color_submenu, "black",  "win.wincolor::black");
			g_menu_append_submenu(menu_top, "1D histogram color", cast(GMenuModel*)color_submenu);

			GMenu* palette_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(palette_submenu, "viridis",   "win.winpalette::viridis");
			g_menu_append(palette_submenu, "grayscale", "win.winpalette::grayscale");
			g_menu_append(palette_submenu, "bluish",    "win.winpalette::bluish");
			g_menu_append(palette_submenu, "rainbow",   "win.winpalette::rainbow");
			g_menu_append(palette_submenu, "hot",       "win.winpalette::hot");
			g_menu_append_submenu(menu_top, "2D histogram palette", cast(GMenuModel*)palette_submenu);
		}

		g_menu_append(menu_top, "keyboard shortcuts", "win.show_keyboard_shortcuts");
		g_menu_append(menu_top, "about fairy",        "win.show_about_window");
		g_menu_append(menu_top, "quit program",       "win.quit_fairy");

		menu_popover = cast(GtkPopoverMenu*)gtk_popover_menu_new_from_model(cast(GMenuModel*)menu_top);
		//gtk_popover_menu_set_position(menu_popover, GTK_POS_BOTTOM);

		button_menu_open = cast(GtkButton*)gtk_button_new();
		gtk_widget_set_parent(cast(GtkWidget*)menu_popover, cast(GtkWidget*)button_menu_open);		

		gtk_button_set_icon_name(button_menu_open, "open-menu-symbolic");
		gtk_header_bar_pack_start(header_bar, cast(GtkWidget*)button_menu_open);
		// GtkButton's "clicked" signal passes (GtkButton* self, gpointer
		// user_data) - only 2 arguments. The previous signature here had 3
		// parameters (self, parameter, user_data), matching a GSimpleAction
		// "activate" callback instead - so "user_data" was actually reading
		// whatever garbage happened to be in an argument register GTK never
		// set, not the real menu_popover pointer. Harmless-looking with the
		// old gtk_widget_set_visible() call (no type check, so it silently
		// no-opped on the garbage pointer instead of ever showing the real
		// popover); gtk_popover_popup()'s GTK_IS_POPOVER() assertion is what
		// actually caught it.
		static extern(C) void button_menu_open_clicked_callback(GtkButton* self, gpointer user_data) {
			import std.stdio;
			writeln("clicked callback");
			auto menu_popover = cast(GtkPopover*)user_data;
			gtk_popover_popup(menu_popover);
		}
		g_signal_connect(button_menu_open, "clicked", &button_menu_open_clicked_callback, menu_popover);

		// Opens the elder control window (ElderWindow, below) - same
		// header-bar button placement as graphics_gtk.d's own
		// `version(elder) { open_elder = new Button("Elder"); ... }`.
		version(elder) {
			button_open_elder = cast(GtkButton*)gtk_button_new_with_label("Elder");
			gtk_header_bar_pack_start(header_bar, cast(GtkWidget*)button_open_elder);
			static extern(C) void button_open_elder_clicked_callback(GtkButton* self, gpointer user_data) {
				ElderWindow.open_or_present(cast(GtkApplication*)user_data);
			}
			g_signal_connect(button_open_elder, "clicked", &button_open_elder_clicked_callback, cast(void*)app);
		}
		//application.setAccelsForAction("win.new_window", ["<Control>n"]);
		new_window_accels   = ["<Control>n"];    new_window_accels_ = [ new_window_accels[0].ptr,   null ];
		close_window_accels = ["<Control>w"];  close_window_accels_ = [ close_window_accels[0].ptr, null ];
		open_session_accels = ["<Control>o"];  open_session_accels_ = [ open_session_accels[0].ptr, null ];
		save_session_accels = ["<Control>s"];  save_session_accels_ = [ save_session_accels[0].ptr, null ];
		fairy_quit_accels   = ["<Control>q"];  fairy_quit_accels_   = [ fairy_quit_accels[0].ptr, null ];
		gtk_application_set_accels_for_action(app, "win.new_window",   new_window_accels_.ptr);
		gtk_application_set_accels_for_action(app, "win.close_window", close_window_accels_.ptr);
		gtk_application_set_accels_for_action(app, "win.open_session", open_session_accels_.ptr);
		gtk_application_set_accels_for_action(app, "win.save_session", save_session_accels_.ptr);
		gtk_application_set_accels_for_action(app, "win.quit_fairy",   fairy_quit_accels_.ptr);


		gtk_window_set_decorated(window, true); // enable window decorations 

		gtk_header_bar_set_title_widget(header_bar, cast(GtkWidget*)header_title);
		gtk_header_bar_set_show_title_buttons(header_bar, true);
		gtk_frame_set_child (cast(GtkFrame*)frame, cast(GtkWidget*)toplevel);
		//gtk_box_append(toplevel, cast(GtkWidget*)header_bar);
		gtk_box_append(toplevel, cast(GtkWidget*)paned);
		gtk_paned_set_position(paned, canvas_properties.gui_paned_value);
		gtk_paned_set_start_child(paned, cast(GtkWidget*)item_view.item_view_box);
		gtk_paned_set_resize_start_child(paned, false);
		gtk_paned_set_shrink_start_child(paned, true);
		gtk_paned_set_end_child(paned, cast(GtkWidget*)plot_widget.main_box);
		gtk_paned_set_resize_end_child(paned, true);
		gtk_paned_set_shrink_end_child(paned, false);


		gtk_window_set_title(window, name.toStringz);
		//gtk_window_set_child(window, cast(GtkWidget*)item_view.scrolled_window);
		gtk_window_set_child(window, cast(GtkWidget*)frame);
		gtk_window_set_titlebar(window, cast(GtkWidget*)header_bar);
		// Tried this because when deactivating window decoration in the constructor the window raises on mouse click (which is undesired)
		// The following code was an attempt to restore the behavior with window decorations (but it didn't work) 
		//g_signal_connect!(GtkWindow*)(window, "realize", &on_realize_callback, cast(gpointer)this);


		gtk_window_present(window);

		if (gdk_is_x11_display(gdk_display_get_default())) {
			// workaround to the fact that GTK4 does not provide API for repositioning windows
			GtkNative *native = gtk_widget_get_native(cast(GtkWidget*)window);
			assert (native !is null, "cannot get GtkNative"); 
			GdkSurface *surface = gtk_native_get_surface(native);
			assert (surface !is null, "cannot get GdkSurface"); 
			Window w = gdk_x11_surface_get_xid(surface);
			GdkDisplay* displayGdk = gdk_display_get_default();
			assert (displayGdk !is null, "cannot get GdkDisplay"); 
			Display* display = gdk_x11_display_get_xdisplay(displayGdk);
			assert (display !is null, "cannot get X11 Display");
			XMoveWindow(display, w, canvas.xpos, canvas.ypos);
			XFlush(display);
		}

	}
	extern(C) static void on_realize_callback (GtkApplication *app, gpointer user_data) {
		auto self = cast(MainWindow)user_data;

		// Tried the following because when deactivating window decoration in the constructor the window raises on mouse click (which is undesired)
		// The following code was an attempt to restore the behavior with window decorations (but it didn't work) 

		// change window properties to NORMAL window. If not doen GTK overrides the behavior of the window manager (like not putting window in foreground on mouse click)
		// compiles and runs without error, but still does not produce the desired effect...
		GtkNative *native = gtk_widget_get_native(cast(GtkWidget*)self.window);
		assert (native !is null, "cannot get GtkNative"); 
		GdkSurface *surface = gtk_native_get_surface(native);
		assert (surface !is null, "cannot get GdkSurface"); 
		Window w = gdk_x11_surface_get_xid(surface);
		GdkDisplay* displayGdk = gdk_display_get_default();
		assert (displayGdk !is null, "cannot get GdkDisplay"); 
		Display* display = gdk_x11_display_get_xdisplay(displayGdk);
		assert (display !is null, "cannot get X11 Display");

		//// set windwo type normal  
		//Atom atom = gdk_x11_get_xatom_by_name_for_display(displayGdk, "_NET_WM_WINDOW_TYPE_NORMAL");
		//Atom atom0 = gdk_x11_get_xatom_by_name_for_display(displayGdk, "_NET_WM_WINDOW_TYPE");
		//XChangeProperty(display, w, atom0, XaAtom.XA_ATOM_, 32, PropMode.Replace, cast(guchar*)&atom, 1);		

		//// Set focus state
		//Atom state_atom = gdk_x11_get_xatom_by_name_for_display(displayGdk, "_NET_WM_STATE");
		//Atom focused_atom = gdk_x11_get_xatom_by_name_for_display(displayGdk, "_NET_WM_STATE_FOCUSED");

		//XChangeProperty(display, w, state_atom, XaAtom.XA_ATOM_, 32, PropMode.Replace, cast(guchar*)&focused_atom, 1);
		//// end of setting window to NORMAL (must be before the call to gtk_window_present(window))
	}


	void update_from_canvas() {
		//assert(item_view !is null);
		//item_view.sync_with_session();
		item_view.sync_with_canvas(canvas);
		plot_widget.sync_with_canvas(canvas);
	}	
	void close() {
		gtk_window_close(cast(GtkWindow*)window);
	}

	// Carries which ui.* function to hand each chosen file to across the
	// async gap between opening a multi-select "open" dialog and its
	// "response" signal - see open_multi_file_dialog() below.
	static class FileOpenContext {
		string function(string) @trusted ui_call;
		this(string function(string) @trusted fn) { ui_call = fn; }
	}

	// Opens a multi-select "open" dialog, optionally filtered to the given
	// glob patterns (plus an "all files" fallback filter) - the same
	// pattern ElderWindow's own mbs_source_choose_clicked_callback already
	// uses, generalized here since graphics_gtk.d has 5 near-identical
	// "open histogram/mfile/CSV file(s) [to import]" actions that only
	// differ in title, optional filter, and which ui.* function each
	// chosen file is handed to.
	static void open_multi_file_dialog(MainWindow window, string title, string[] patterns, string filter_name, string function(string) @trusted ui_call)
	{
		GtkWidget* dialog = gtk_file_chooser_dialog_new(title.toStringz, window.window,
			GTK_FILE_CHOOSER_ACTION_OPEN, "Open", GTK_RESPONSE_ACCEPT, null);
		auto chooser = cast(GtkFileChooser*)dialog;
		gtk_file_chooser_set_select_multiple(chooser, true);
		if (patterns.length > 0) {
			auto filter = cast(GtkFileFilter*)gtk_file_filter_new();
			foreach (p; patterns) gtk_file_filter_add_pattern(filter, p.toStringz);
			gtk_file_filter_set_name(filter, filter_name.toStringz);
			gtk_file_chooser_add_filter(chooser, filter);
			auto all_filter = cast(GtkFileFilter*)gtk_file_filter_new();
			gtk_file_filter_add_pattern(all_filter, "*");
			gtk_file_filter_set_name(all_filter, "all files");
			gtk_file_chooser_add_filter(chooser, all_filter);
		}
		gtk_window_present(cast(GtkWindow*)dialog);
		g_signal_connect(dialog, "response", &open_multi_file_dialog_response_callback, cast(void*)new FileOpenContext(ui_call));
	}
	extern(C) static void open_multi_file_dialog_response_callback(GtkDialog* dialog, int response, gpointer user_data)
	{
		auto ctx = cast(FileOpenContext)user_data;
		if (response == GTK_RESPONSE_ACCEPT) {
			auto chooser = cast(GtkFileChooser*)dialog;
			GListModel* files = gtk_file_chooser_get_files(chooser);
			import std.conv : to;
			import std.file : getcwd;
			import std.string : startsWith;
			string cwd = getcwd();
			uint n = g_list_model_get_n_items(files);
			foreach (i; 0 .. n) {
				GFile* f = cast(GFile*) g_list_model_get_item(files, i);
				string path = g_file_get_path(f).to!string;
				if (path.startsWith(cwd ~ "/")) path = path[cwd.length + 1 .. $];
				g_object_unref(f);
				try {
					ctx.ui_call(path);
				} catch (Exception e) {
					import std.stdio;
					writeln(path, ": ", e.msg);
				}
			}
			g_object_unref(files);
		}
		gtk_window_destroy(cast(GtkWindow*)dialog);
	}
	extern(C) static void hide_callback(GtkWidget*, gpointer user_data) {
		import fairy;
		string name = *(cast(string*)user_data);
		try {
			auto mw = name in Gtk4NativeGui.main_windows;
			if (mw !is null) {
				// Unparent the two popovers (item_view.popup and
				// menu_popover) before this window is dropped from our own
				// bookkeeping for good. gtk_window_set_hide_on_close() only
				// ever hides this window - it's never actually destroyed
				// until the whole GtkApplication shuts down - and
				// gtk_widget_set_parent() (used for both of these, since a
				// popover isn't a normal container child) is never
				// automatically undone by a parent's own destruction.
				// Left attached, GTK logs "Finalizing GtkColumnView/
				// GtkButton ..., but it still has children left" for each
				// one once that eventual shutdown-time teardown runs.
				gtk_widget_unparent(cast(GtkWidget*)mw.item_view.popup);
				gtk_widget_unparent(cast(GtkWidget*)mw.menu_popover);
				Gtk4NativeGui.main_windows.remove(name);
			}
			fairy.session.close_window(name);
		} catch (Exception e) {
			// nothing
			// we land here if the close was executed from command line
			// then fairy.sesssion.close_window is executed once called from command line
			// and again if the window gets a Hide-notification
		}
	}
	extern(C) static void realize_callback(GtkWidget* window, gpointer user_data) {
		auto canvas = cast(CanvasProperties*)user_data;
		if (set_window_position(cast(GtkWindow*)window, canvas.xpos, canvas.ypos)) {
			//import std.stdio;
			//writeln("++worked");
		} else {
			//import std.stdio;
			//writeln("not worked");
		}
	}

}


struct MyItemView {
	struct Tree
	{
		string fullname;
		bool expanded;
		bool filtered_out; // set by recompute_filter_visibility(); hides this node from the string_list it feeds
		Tree[string] children;
		bool has_visible_children() {
			foreach (ref child; children) if (!child.filtered_out) return true;
			return false;
		}
		Tree* find_node(string fullname) {
			Tree* find_helper(Tree* node, string[] parts) {
				//import std.stdio;
				//writeln("find_helper ", fullname, "   ", parts);
				if (parts.length == 0) return node;
				auto child = parts[0] in node.children;
				if (child is null) return null;
				//writeln(" recurse down into child ", child.fullname);
				return find_helper(child, parts[1..$]);
			}
			import std.stdio;
			import std.array;
			auto parts = fullname.split('/');
			//writeln("find ", fullname, "  in node ", this.fullname);
			if (parts[0] != this.fullname) return null;
			return find_helper(&this, parts[1..$]);
		}
		void print(int depth = 0) {
			import std.array, std.algorithm;
			if (children.length == 0) return;
			foreach(child_name; children.byKey.array.sort) {
				import std.stdio;
				foreach(i;0..depth) write("   ");
				writeln(child_name, "    ", children[child_name].fullname);
				children[child_name].print(depth+1);
			}
		}
		void add_helper(string[] parts) {
			if (parts.length == 0) return;
			if ((parts[0] in children) is null) 
				children[parts[0]] = Tree(fullname~'/'~parts[0]);
			if (parts.length == 1) return;
			children[parts[0]].add_helper(parts[1..$]);
		}
		void add(string fullname) {
			//import std.stdio;
			//writeln("Tree.add(", fullname, ")");
			import std.algorithm, std.range;
			add_helper(fullname.split('/'));
		}

		// Returns true if this node is now childless, so the caller can decide whether
		// to prune it. A row can be BOTH an item and a folder (e.g. a Hist2 that also
		// has gate/projection items nested under it), so pruning a now-childless node
		// must not discard it if it's still a real, independent session item -
		// *unless* this node is itself the exact item being removed (parts.length==1
		// at the point its parent is considering it), in which case it must always be
		// pruned once childless: fairy.d's own remove_item() calls into the GUI
		// *before* actually removing the name from session.items, so checking
		// session.items for the exact target here would always see it as "still
		// present" and wrongly keep it.
		bool remove_helper(string[] parts) {
			if (parts.length == 0) return children.length == 0;
			auto child = parts[0] in children;
			if (child is null) return false;
			if (child.remove_helper(parts[1..$])) {
				bool child_is_exact_target = (parts.length == 1);
				bool keep_child_anyway = false;
				if (!child_is_exact_target) {
					import fairy, std.algorithm;
					keep_child_anyway = fairy.session.items.byKey.canFind(child.fullname[6..$]);
				}
				if (!keep_child_anyway) children.remove(parts[0]);
			}
			return children.length == 0;
		}
		void remove(string fullname) {
			import std.algorithm, std.range;
			remove_helper(fullname.split('/'));
		}
	}
	auto root_node = new Tree("fairy");

	import fairy, item;
	import std.datetime, std.datetime.stopwatch;
	StopWatch time_since_last_refresh_string_list;
	bool refresh_string_list_is_sceduled;
	extern(C) static gboolean scheculed_refresh_string_list(gpointer user_data) {
		MainWindow main_window = cast(MainWindow)user_data;
		main_window.item_view.recompute_filter_visibility();
		main_window.item_view.time_since_last_refresh_string_list.reset();
		main_window.item_view.refresh_string_list_is_sceduled = false;
		return false; // execute only once
	}
	// Nodes whose own children changed since the last refresh and that
	// therefore need their GtkTreeListModel row re-expanded (if currently
	// expanded) to pick up the change - see refresh_node_children()'s own
	// comment for why a plain refresh_string_list() alone isn't enough for
	// this. Accumulated here instead of acted on immediately so the
	// debounced addItem() path (multiple additions coalesced into one
	// eventual refresh) still gets every affected parent refreshed, not
	// just whichever happened to trigger the actual refresh call.
	bool[string] pending_parent_refreshes;
	// root_node is actually one shared Tree, reused by every window's own
	// MyItemView (MyItemView(main_window)'s positional struct-literal
	// construction leaves every field but main_window at its default
	// value, and - unlike a manifest constant - a field initializer with a
	// runtime new expression like root_node's is only ever evaluated once
	// to produce that default, not freshly per construction). This walk-up
	// must therefore be done exactly ONCE per add/remove event, against
	// that one shared tree, by whichever window handles the event first -
	// Gtk4NativeGui.add_item()/remove_item() do this before looping over
	// every window's own addItem()/removeItem() call, instead of each
	// window redundantly (and, worse, incorrectly - see below)
	// recomputing it against a tree other windows may have already
	// mutated. Walks up from the immediate parent until finding an
	// ancestor P that exists in root_node *on the side of the mutation
	// where it is unaffected* - the caller decides that side by calling
	// this either before growing the tree (addItem(), so a not-yet-created
	// intermediate folder correctly keeps walking past itself up to
	// whichever existing ancestor is about to gain a new child) or after
	// shrinking it (removeItem(), so an already-pruned intermediate folder
	// - removing the last child of a pure (non-item) folder cascades
	// Tree.remove_helper() up, pruning that folder too, and the one above
	// it, and so on - likewise keeps walking past itself up to whichever
	// ancestor survived). P is the ancestor whose own children list
	// actually changed (gained or lost an entry).
	//
	// P's own *parent* G gets refreshed too (the walk simply continues one
	// more step - every node that exists has its own parent already
	// existing too, by Tree.add_helper()'s own invariant, so G is just
	// whichever ancestor the walk-up would find next): refreshing P alone
	// fixes P's displayed *children*, but refresh_node_children(P) only
	// re-expands P's row, which GTK never rebinds just from that - so it
	// never re-examines whether P itself should still show an expander.
	// That's set once, when P's own row was bound, from
	// node.has_visible_children() at that time (see
	// signal_list_item_factory_bind()'s own comment) - if P went from
	// having children to having none (or vice versa) since then, only
	// rebinding P's row, by refreshing G's children, picks that up; e.g.
	// removing the last child of an "item" that's also a real item in its
	// own right (so P itself survives, per Tree.remove_helper()'s own
	// keep_child_anyway) must still drop P's now-stale expander arrow.
	//
	// Returns up to 2 entries, outermost (G, if found) first so a caller
	// adding both to an order-independent set (e.g. the bool[string]
	// pending_parent_refreshes below) doesn't need to care which is which.
	// Empty if fullname is already top-level (no existing ancestor at
	// all - refresh_string_list()'s own top-level diffing already covers
	// that) or if P itself is top-level (no G above it to rebind P's own
	// row - not yet handled, no report of this specific edge case so far).
	static string[] find_ancestors_to_refresh(Tree* root_node, string fullname) {
		import std.string : lastIndexOf;
		string[] found;
		string remaining = fullname;
		while (found.length < 2) {
			auto idx = remaining.lastIndexOf('/');
			if (idx < 0) break;
			remaining = remaining[0..idx];
			auto node_fullname = "fairy/" ~ remaining;
			if (root_node.find_node(node_fullname) !is null) found = [node_fullname] ~ found;
		}
		return found;
	}
	void addItem(string fullname, Item item) {
		import core.time;
		if (time_since_last_refresh_string_list.peek.total!"msecs" > 250) {
			recompute_filter_visibility();
			main_window.item_view.time_since_last_refresh_string_list.reset();
		} else {
			if (!refresh_string_list_is_sceduled) {
				refresh_string_list_is_sceduled = true;
				g_timeout_add(250, &scheculed_refresh_string_list, cast(gpointer)main_window);
			}
		}
	}
	void removeItem(string fullname) {
		recompute_filter_visibility();
		import std.algorithm;
		if (main_window.canvas.itemnames.canFind(fullname)) {
			string[] itemnames;
			foreach(itemname; main_window.canvas.itemnames) {
				if (itemname != fullname) {
					itemnames ~= itemname;
				}
			}
			main_window.canvas.itemnames = itemnames;
		}
		gtk_widget_queue_draw(cast(GtkWidget*)main_window.plot_widget.drawing_area);
	}

	void refresh_string_list(bool expand_parents_of_selected = true) {
		import std.stdio, std.array, std.algorithm;
		// remember the expansion state (iterate over all items in the list)
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)treelistmodel); ++i) {
			GtkTreeListRow* row = gtk_tree_list_model_get_row(treelistmodel, i);
			if (gtk_tree_list_row_is_expandable(row)) {
				auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
				const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
				import std.conv;
				auto fullname = str.to!string;
				auto node = root_node.find_node(fullname);
				if (node !is null) node.expanded = gtk_tree_list_row_get_expanded(row)?true:false;
				//writeln("row ", i,  "(", fullname, "): ", gtk_tree_list_row_get_expanded(row));
			}
		}

		// this expands all parents of all shown items in the item_view
		// the purpose is that when a session is opened, it is obvious which items are shown in the item_view 
		// this is a nice feature but in combination with elderpt creating a lot of histograms this slows 
		// down the startup of elderpt significantly => TODO find out why and improve it! Deacitvate it for now.
		
		if (expand_parents_of_selected)
		{
			foreach(itemname; main_window.canvas.itemnames) {
				auto fullitemname = ["fairy"] ~ itemname.split('/');
				while (fullitemname.length > 0) {
					import std.conv;
					auto node = root_node.find_node(fullitemname.join('/').to!string);
					if (node !is null) node.expanded = true;
					fullitemname = fullitemname[0..$-1];
				}
			}
		}


		// Compute the desired top-level list (sorted, skipping anything
		// recompute_filter_visibility() decided isn't visible) and compare
		// it against what's already in string_list before touching
		// anything. Clearing and re-appending unconditionally would tear
		// down and recreate every top-level row's own widget (each
		// gtk_string_list_append() makes a brand new GtkStringObject, so
		// GtkTreeListModel treats even an unchanged name as a new row,
		// re-running signal_list_item_factory_bind() for it) - visible as
		// every top-level row's checkbox flickering, even ones this
		// particular change had nothing to do with (e.g. toggling a
		// nested item's "shown" checkbox calls this via
		// tree_view_checkbutton_toggle(), which has no reason to touch any
		// *unrelated* top-level row at all).
		import std.conv;
		string[] desired;
		foreach (child_name; root_node.children.byKey.array.sort) {
			if (root_node.children[child_name].filtered_out) continue;
			desired ~= root_node.children[child_name].fullname;
		}
		bool unchanged = (g_list_model_get_n_items(cast(GListModel*)string_list) == desired.length);
		if (unchanged) {
			foreach (i, name; desired) {
				auto str_obj = cast(GtkStringObject*)g_list_model_get_item(cast(GListModel*)string_list, cast(uint)i);
				bool matches = gtk_string_object_get_string(str_obj).to!string == name;
				g_object_unref(str_obj);
				if (!matches) { unchanged = false; break; }
			}
		}
		if (!unchanged) {
			gtk_string_list_splice(string_list,
				                   0, g_list_model_get_n_items(cast(GListModel*)string_list),
				                   null);
			foreach (name; desired) gtk_string_list_append(string_list, name.toStringz);
		}

		// apply the expansion state (iterate over all items in the list)
		apply_remembered_expansion_state();
	}

	// Re-applies each row's remembered Tree.expanded flag, read fresh from
	// root_node (not snapshotted) so it reflects whatever the "remember"
	// loop above (or an earlier window's own refresh_string_list() call,
	// since node.expanded lives on the shared root_node - see
	// find_ancestors_to_refresh()'s own comment) last saved. Needed in two
	// different places: at the end of refresh_string_list() itself (to
	// restore state across its own top-level splice+rebuild), and again at
	// the end of refresh_node_children() (below) - collapsing+re-expanding
	// a row to pick up its own changed children replaces that row's entire
	// child GtkStringList with a brand new one, so every *sibling* under
	// the SAME parent (not just the row whose children actually changed)
	// gets a brand new GtkStringObject-wrapped row too, which GTK always
	// starts out collapsed - e.g. removing "r/a/b" (the last child of a
	// real item "r/a", so "r/a" survives but needs its own stale expander
	// refreshed - see find_ancestors_to_refresh()'s own comment) refreshes
	// "r"'s children to rebind "r/a"'s row, which, as a side effect, also
	// silently collapses an unrelated already-expanded sibling "r/a2" -
	// unless this gets called right after to restore it.
	void apply_remembered_expansion_state() {
		import std.conv;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)treelistmodel); ++i) {
			GtkTreeListRow* row = gtk_tree_list_model_get_row(treelistmodel, i);
			if (gtk_tree_list_row_is_expandable(row)) {
				auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
				const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
				auto fullname = str.to!string;
				// find_node() can legitimately return null here: this loop
				// walks every row GtkTreeListModel currently has, which can
				// include a now-stale row for a node root_node.remove() just
				// pruned - the "unchanged" skip above means an unrelated
				// top-level rebuild no longer incidentally forces every
				// already-expanded row's own child list to be requeried
				// fresh, so a removed descendant's stale row can still be
				// sitting in an *expanded* parent's cached child list for a
				// moment. Matches the same node-may-be-null handling the
				// "remember the expansion state" loop above already has.
				auto node = root_node.find_node(fullname);
				if (node !is null && node.expanded) {
					gtk_tree_list_row_set_expanded(row,true);
				}
				//writeln("row ", i,  "(", fullname, "): ", gtk_tree_list_row_get_expanded(row));
			}
		}
	}

	// Recomputes Tree.filtered_out for every node, which refresh_string_list()
	// (called at the end here) consults - ported from graphics_gtk.d's own
	// recompute_filter_visibility(). Bottom-up: an item row is visible if it
	// passes the active filter criteria itself; a folder row is visible if
	// any of its descendants is visible, so that a matching item stays
	// reachable even when the folder containing it doesn't itself match.
	// Call this whenever the filter bar changes, or whenever item names or
	// "shown" (canvas.itemnames) state change.
	void recompute_filter_visibility() {
		import fairy;
		import std.conv, std.algorithm, std.uni, std.regex;
		bool filter_active  = gtk_check_button_get_active(filter_check)         ? true : false;
		bool regex_active   = gtk_check_button_get_active(regex_check)          ? true : false;
		bool shown_active   = gtk_check_button_get_active(shown_check)          ? true : false;
		bool case_sensitive = gtk_check_button_get_active(case_sensitive_check) ? true : false;
		string text = gtk_editable_get_text(cast(GtkEditable*)filter_entry).to!string;

		bool item_passes_filter(string itemname) {
			if (shown_active && !main_window.canvas.itemnames.canFind(itemname)) return false;
			if (filter_active && text.length > 0) {
				if (regex_active) {
					try {
						auto re = case_sensitive ? regex(text) : regex(text, "i");
						if (matchFirst(itemname, re).empty) return false;
					} catch (Exception e) {
						// invalid/incomplete regex while typing: don't hide anything until it becomes valid again
					}
				} else {
					if (case_sensitive) { if (!itemname.canFind(text)) return false; }
					else                 { if (!itemname.toLower.canFind(text.toLower)) return false; }
				}
			}
			return true;
		}

		bool visit(Tree* node) {
			bool any_descendant_visible = false;
			foreach (key, ref child; node.children) {
				string itemname = child.fullname[6..$]; // strip the "fairy/" root prefix
				bool children_visible = visit(&child); // always called: a no-op (returns false) when child has no children
				// fairy.d's own add_item()/remove_item() call into the GUI
				// *before* actually adding/removing the name in
				// session.items, so a just-added leaf can still be missing
				// from session.items at exactly this point - checking
				// session.items.byKey.canFind() alone would then wrongly
				// filter it out the first time it's ever drawn. This Tree
				// structure never creates a purely-empty leaf node (every
				// node exists because *some* fullname was add()ed through
				// it), so a childless node is always a real item,
				// regardless of session.items' own timing; a node that
				// also has children (e.g. a Hist2 that's also a folder for
				// its own gate/projection items) only counts as an item
				// when session.items actually has it, same as before.
				bool is_item = child.children.length == 0 || session.items.byKey.canFind(itemname);
				bool self_visible = is_item && item_passes_filter(itemname);
				bool visible = self_visible || children_visible;
				child.filtered_out = !visible;
				if (visible) any_descendant_visible = true;
			}
			return any_descendant_visible;
		}
		visit(root_node);
		refresh_string_list();

		// Refresh any already-expanded row whose own children changed since
		// the last call (see mark_parent_for_refresh()/refresh_node_children()'s
		// own comments for why refresh_string_list() alone doesn't do this
		// for a nested addition/removal that leaves the top-level list
		// itself unchanged).
		foreach (fullname, _; pending_parent_refreshes) refresh_node_children(fullname);
		pending_parent_refreshes.clear();
	}

	// There is no direct GtkTreeListModel API to invalidate a specific
	// row's already-created child GtkStringList once handed off to it
	// (treelist_listmodel_create() is otherwise only ever called again
	// when a row is freshly (re)created, e.g. by refresh_string_list()'s
	// own top-level splice+rebuild) - collapsing then re-expanding the row
	// is the one documented way to make GtkTreeListModel call
	// treelist_listmodel_create() again for it, picking up whatever
	// root_node.add()/remove() just changed about its children. A no-op
	// if the row isn't currently visible+expanded: the next time it does
	// get expanded, treelist_listmodel_create() reads root_node live
	// anyway, so there's nothing stale to fix there.
	void refresh_node_children(string fullname) {
		import std.conv;
		bool found = false;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)treelistmodel); ++i) {
			GtkTreeListRow* row = gtk_tree_list_model_get_row(treelistmodel, i);
			if (!gtk_tree_list_row_is_expandable(row)) continue;
			if (!gtk_tree_list_row_get_expanded(row)) continue;
			auto str_obj = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			if (str.to!string == fullname) {
				gtk_tree_list_row_set_expanded(row, false);
				gtk_tree_list_row_set_expanded(row, true);
				found = true;
				break;
			}
		}
		// The collapse+re-expand above replaces fullname's entire child
		// GtkStringList with a brand new one, so every sibling row under
		// fullname (not just whichever one needed its own children
		// refreshed) comes back freshly created and, per GTK, starts out
		// collapsed - see apply_remembered_expansion_state()'s own comment
		// for why that needs restoring here, right after, rather than
		// relying on refresh_string_list()'s own already-finished call.
		if (found) apply_remembered_expansion_state();
	}

	GtkStringList*       string_list;
	ulong string_list_signal_setup, string_list_signal_bind, string_list_signal_unbind, string_list_signal_teardown;
	GtkTreeListModel*    treelistmodel;
	GtkSelectionModel*   selection_model;
	GtkListItemFactory*  signal_list_item_factory;
	GtkColumnViewColumn* col1;
	GtkColumnView*       col_view;
	GtkScrolledWindow*   scrolled_window;

	// item name filter bar: a text entry plus 4 checkboxes ("filter",
	// "regex", "shown", "case sensitive") - see recompute_filter_visibility()
	GtkBox*            item_view_box; // wraps filter_bar_scrolled_window + scrolled_window; this is what MainWindow actually places into its paned
	GtkScrolledWindow* filter_bar_scrolled_window; // lets the filter bar scroll sideways instead of forcing the left pane wide
	GtkBox*            filter_bar;
	GtkEntry*          filter_entry;
	GtkCheckButton*    filter_check;
	GtkCheckButton*    regex_check;
	GtkCheckButton*    shown_check;
	GtkCheckButton*    case_sensitive_check; // unchecked (the default) means filtering is case-insensitive

	// the actions
	GSimpleAction* show_all_selected;
	GSimpleAction* hide_all_selected;
	GSimpleAction* reset_all_selected;
	GSimpleAction* expand_all_recursive;
	GSimpleAction* remove_all_selected;
	GSimpleAction* itemname_to_clipboard;
	GSimpleAction* hist2d_projection_x;
	GSimpleAction* hist2d_projection_y;
	GSimpleAction* fit_action; // one parameterized action for every chi2/log-L fitter entry, see create_fitter() below
	GSimpleAction* project_bg_action; // one parameterized action for the 4 background-subtracted projection entries, see hist2d_projection_bg() below
	GSimpleAction* add_marker_action; // see create_marker() below
	GSimpleAction* export_action; // see export_selected() below
	GSimpleAction* integrate_action; // one parameterized action for the 3 constant/linear/quadratic-bg entries, see integrate_bg() below
	GSimpleAction* properties_action; // see open_properties_for_selected() below
	GSimpleAction* show_in_new_window_action; // see show_selected_in_new_window() below

	GMenu*           menu;        // the menu structure
	GtkPopoverMenu*  popup;       // the widget
	GtkGestureClick* right_click; // the action that makes the popup widget appear

	MainWindow main_window; // reference to main_window we live in

	this(MainWindow window) {
		main_window = window;
		string_list = gtk_string_list_new(null); // this implements GListModel
		time_since_last_refresh_string_list = StopWatch(AutoStart.yes);

		// sync with session
		import fairy;
		import std.stdio, std.array, std.algorithm;
		foreach (item_name; session.items.byKey) {
			//import std.stdio;
			//writeln("MainWindow this root_node.add(", item_name, ")");
			root_node.add(item_name);
		}
		//writeln("=========== print root node ==========");
		//root_node.print();
		//writeln("=========== print root node ==========");
		foreach (child_name; root_node.children.byKey.array.sort) {
			gtk_string_list_append(string_list, root_node.children[child_name].fullname.toStringz);
		}

		//gtk_string_list_append(string_list, "item1");
		//gtk_string_list_append(string_list, "item2");
		gboolean passthrough;
		gboolean autoexpand;
		treelistmodel = cast(GtkTreeListModel*)gtk_tree_list_model_new(cast(GListModel*)string_list,
		                                                               passthrough=false, 
		                                                               autoexpand=false,
		                                                               &treelist_listmodel_create,
		                                                               cast(void*)main_window,
		                                                               null);
		selection_model = cast(GtkSelectionModel*)gtk_multi_selection_new(cast(GListModel*)treelistmodel);
		signal_list_item_factory    = gtk_signal_list_item_factory_new();
		string_list_signal_setup    = g_signal_connect(signal_list_item_factory, "setup",    &signal_list_item_factory_setup,    cast(void*)main_window);
		string_list_signal_bind     = g_signal_connect(signal_list_item_factory, "bind",     &signal_list_item_factory_bind,     cast(void*)main_window);
		string_list_signal_unbind   = g_signal_connect(signal_list_item_factory, "unbind",   &signal_list_item_factory_unbind,   cast(void*)main_window);
		string_list_signal_teardown = g_signal_connect(signal_list_item_factory, "teardown", &signal_list_item_factory_teardown, cast(void*)main_window);
		col1 = cast(GtkColumnViewColumn*)gtk_column_view_column_new("Items", signal_list_item_factory);
		col_view = cast(GtkColumnView*)gtk_column_view_new(selection_model);
		gtk_column_view_append_column(col_view, col1);

		// GTK4's default theme gives every GtkListView/GtkColumnView row
		// a much taller min-height/vertical padding than GTK3's
		// GtkTreeView ever had - scoped to just this column view (the
		// "fairy-item-view" css class) rather than overriding every
		// list/column view in the app, since other GTK4 widgets should
		// keep the theme's normal row sizing. Only top/bottom padding is
		// touched (never the shorthand "padding") - a left/right component
		// would desync the column view's own cached minimum width from its
		// actual content width ("Trying to measure GtkColumnListView ...
		// but it needs at least N" warnings, off by exactly twice whatever
		// horizontal padding got added).
		//
		// The row's own padding was only ever part of the gap: GTK4's
		// default theme also pads/sizes the checkbutton (and its check
		// indicator) and the label more generously than GTK3's CellRenderer
		// layout ever did, and that extra height isn't touched by the row's
		// own min-height/padding at all - each of those gets the same
		// treatment here, to actually get back to something GTK3-sized
		// rather than just shrinking the row around unchanged, still-tall
		// content.
		gtk_widget_add_css_class(cast(GtkWidget*)col_view, "fairy-item-view");
		{
			GtkCssProvider* provider = gtk_css_provider_new();
			gtk_css_provider_load_from_data(provider,
				"columnview.fairy-item-view > listview > row { min-height: 0px; padding-top: 1px; padding-bottom: 1px; }"
				~ "columnview.fairy-item-view cell { padding-top: 0px; padding-bottom: 0px; min-height: 0px; }"
				~ "columnview.fairy-item-view treeexpander { padding-top: 0px; padding-bottom: 0px; min-height: 0px; }"
				~ "columnview.fairy-item-view label { padding-top: 0px; padding-bottom: 0px; margin-top: 0px; margin-bottom: 0px; }"
				~ "columnview.fairy-item-view checkbutton { padding-top: 0px; padding-bottom: 0px; margin-top: 0px; margin-bottom: 0px; min-height: 0px; }"
				~ "columnview.fairy-item-view checkbutton check { padding: 2px; margin: 0px; min-height: 0px; min-width: 0px; }",
				-1);
			gtk_style_context_add_provider_for_display(gdk_display_get_default(),
				cast(GtkStyleProvider*)provider, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
			g_object_unref(provider);
		}

		scrolled_window = cast(GtkScrolledWindow*)gtk_scrolled_window_new();
		gtk_scrolled_window_set_child(scrolled_window, cast(GtkWidget*)col_view);
		gtk_widget_set_size_request (cast(GtkWidget*)scrolled_window, 100, 100);
		gtk_widget_set_vexpand(cast(GtkWidget*)scrolled_window, true); // let the tree take the remaining vertical space below the filter bar

		// item name filter bar: typing in filter_entry, or toggling any of the checkboxes,
		// recomputes which rows are visible (see recompute_filter_visibility()). "filter" is the
		// master on/off switch (so the filter text can be prepared without hiding anything until
		// it's ready), "shown" filters by whether the item is currently shown in this window
		// instead of by name, and "case sensitive" (unchecked, the default) makes the name/regex
		// match case-insensitive. Ported from graphics_gtk.d's own filter bar.
		filter_bar = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		filter_entry = cast(GtkEntry*)gtk_entry_new();
		gtk_entry_set_placeholder_text(filter_entry, "filter itemname...".toStringz);
		if (main_window.canvas.filter_entry !is null)
			gtk_editable_set_text(cast(GtkEditable*)filter_entry, main_window.canvas.filter_entry.toStringz);
		gtk_widget_set_hexpand(cast(GtkWidget*)filter_entry, true);
		filter_check = cast(GtkCheckButton*)gtk_check_button_new_with_label("filter");
		gtk_check_button_set_active(filter_check, main_window.canvas.filter_active);
		regex_check = cast(GtkCheckButton*)gtk_check_button_new_with_label("regex");
		gtk_check_button_set_active(regex_check, main_window.canvas.filter_regex);
		shown_check = cast(GtkCheckButton*)gtk_check_button_new_with_label("shown");
		gtk_check_button_set_active(shown_check, main_window.canvas.filter_shown);
		case_sensitive_check = cast(GtkCheckButton*)gtk_check_button_new_with_label("case sensitive");
		gtk_check_button_set_active(case_sensitive_check, main_window.canvas.filter_case_sensitive);
		gtk_widget_set_size_request (cast(GtkWidget*)filter_entry, 100, 1);
		gtk_box_append(filter_bar, cast(GtkWidget*)filter_entry);
		gtk_box_append(filter_bar, cast(GtkWidget*)filter_check);
		gtk_box_append(filter_bar, cast(GtkWidget*)regex_check);
		gtk_box_append(filter_bar, cast(GtkWidget*)shown_check);
		gtk_box_append(filter_bar, cast(GtkWidget*)case_sensitive_check);

		extern(C) static void filter_entry_changed(GtkEditable* self, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			import std.conv;
			main_window.canvas.filter_entry = gtk_editable_get_text(self).to!string;
			main_window.item_view.recompute_filter_visibility();
		}
		g_signal_connect(filter_entry, "changed", &filter_entry_changed, cast(void*)main_window);
		extern(C) static void filter_check_toggled(GtkCheckButton* self, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			main_window.canvas.filter_active = gtk_check_button_get_active(self) ? true : false;
			main_window.item_view.recompute_filter_visibility();
		}
		g_signal_connect(filter_check, "toggled", &filter_check_toggled, cast(void*)main_window);
		extern(C) static void regex_check_toggled(GtkCheckButton* self, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			main_window.canvas.filter_regex = gtk_check_button_get_active(self) ? true : false;
			main_window.item_view.recompute_filter_visibility();
		}
		g_signal_connect(regex_check, "toggled", &regex_check_toggled, cast(void*)main_window);
		extern(C) static void shown_check_toggled(GtkCheckButton* self, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			main_window.canvas.filter_shown = gtk_check_button_get_active(self) ? true : false;
			main_window.item_view.recompute_filter_visibility();
		}
		g_signal_connect(shown_check, "toggled", &shown_check_toggled, cast(void*)main_window);
		extern(C) static void case_sensitive_check_toggled(GtkCheckButton* self, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			main_window.canvas.filter_case_sensitive = gtk_check_button_get_active(self) ? true : false;
			main_window.item_view.recompute_filter_visibility();
		}
		g_signal_connect(case_sensitive_check, "toggled", &case_sensitive_check_toggled, cast(void*)main_window);

		filter_bar_scrolled_window = cast(GtkScrolledWindow*)gtk_scrolled_window_new();
		gtk_scrolled_window_set_policy(filter_bar_scrolled_window, GTK_POLICY_AUTOMATIC, GTK_POLICY_NEVER);
		gtk_scrolled_window_set_propagate_natural_height(filter_bar_scrolled_window, true); // stay only as tall as the filter bar itself needs
		gtk_scrolled_window_set_child(filter_bar_scrolled_window, cast(GtkWidget*)filter_bar);

		item_view_box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		gtk_box_append(item_view_box, cast(GtkWidget*)scrolled_window);
		gtk_box_append(item_view_box, cast(GtkWidget*)filter_bar_scrolled_window);


		//static extern(C) void show_selected_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
		//	import std.stdio;
		//	writeln("show selected");
		//	MainWindow main_window = cast(MainWindow)user_data;
		//	//GtkBitset* selected = gtk_selection_model_get_selection(cast(GtkSelectionModel*)main_window.item_view.selection_model);
		//	//auto n_selected = gtk_bitset_get_size(selected);
		//	//writeln("n_selected = ", n_selected);
		//	//for (int j = 0; j < n_selected; ++j) {
		//	//	int i = gtk_bitset_get_nth(selected, j);
		//	//	GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
		//	for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
		//		GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
		//		//writeln("expbandable ", gtk_tree_list_row_is_expandable(row));
		//		//if (gtk_tree_list_row_is_expandable(row)) {
		//		//	gtk_tree_list_row_set_expanded(row,true);
		//			if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
		//				auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
		//				const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
		//				import std.conv;
		//				auto fullname = str.to!string;
		//				writeln("fullname ", fullname);
		//				import ui;
		//				ui.show(fullname[6..$], main_window.name, "true");
		//			}

		//			//main_window.item_view.root_node.find_node(fullname).expanded = true;
		//		//}
		//	}
		//	//main_window.item_view.refresh_string_list();
		//	//g_object_unref(cast(GObject*)selected);
		//}
		static extern(C) void show_all_selected_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
					auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
					const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
					import std.conv;
					auto fullname = str.to!string;
					import ui;
					ui.show(fullname[6..$], main_window.name, "all");
				}
			}
		}
		static extern(C) void hide_all_selected_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
					auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
					const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
					import std.conv;
					auto fullname = str.to!string;
					import ui;
					ui.show(fullname[6..$], main_window.name, "none");
				}
			}
		}
		static extern(C) void reset_all_selected_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
					auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
					const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
					import std.conv;
					auto fullname = str.to!string;
					fullname = fullname[6..$];
					import ui;
					if (fairy.session.items.byKey.canFind(fullname)) ui.reset(fullname);
				}
			}
		}
		static extern(C) void expand_all_recursive_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_tree_list_row_is_expandable(row)) {
					gtk_tree_list_row_set_expanded(row,true);
				}
			}
		}
		static extern(C) void remove_all_selected_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
					auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
					const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
					import std.conv;
					auto fullname = str.to!string;
					fullname = fullname[6..$];
					import fairy;
					if (fairy.session.items.byKey.canFind(fullname)) Gtk4NativeGui.removed ~= fullname;
				}
			}
			immutable ulong refresh_period_ms = 1;
			g_timeout_add(refresh_period_ms, &Gtk4NativeGui.remove_callback, null);

		}


		static extern(C) void itemname_to_clipboard_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;

			GdkClipboard *clipboard = gdk_display_get_clipboard(gdk_display_get_default());

			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
					auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
					const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
					import std.conv;
					auto fullname = str.to!string;
					fullname = fullname[6..$];
					gdk_clipboard_set_text(clipboard,fullname.toStringz);
				}
			}
		}

		static extern(C) void hist2d_projection_xy_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data, char xy) {
			MainWindow main_window = cast(MainWindow)user_data;

			for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
				GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
				if (gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) {
					import std.stdio;
					auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
					const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);
					import std.conv;
					auto fullname = str.to!string;
					fullname = fullname[6..$];
					import fairy, ui;
					if (session.items.byKey.canFind(fullname)) {
						import histogram, gate;
						auto source = cast(Hist2ProjectionSource)session.items[fullname].item;
						if (source !is null) {
						//writeln("found selected projection source: ", fullname);
							auto gatename = fullname ~ "/"~xy~"_gate";
							auto projname = fullname ~ "/"~xy~"_projection";
							int dim = (xy=='x')?1:0;
							auto left  = main_window.canvas.transform[dim].min; 
							auto right = main_window.canvas.transform[dim].max;
							auto w = right-left;
							left += 3*w/8;
							right -= 3*w/8; 
							import cmdline;
							xy = (xy=='x')?'y':'x';
							string windowname;
							foreach(n  ;0..100) {
								windowname = "projection"~n.to!string;
								if ((windowname in Gtk4NativeGui.main_windows) is null) break;
							}
							string command =
								"gate1d "~gatename~" "~left.to!string~" "~right.to!string~" "~xy~"\n"~
								"hist2projector "~projname~" "~fullname~" "~gatename~"\n"~
								"win       "~windowname~"\n"~
								"show      "~projname~" "~windowname~"\n"~
								"winfastpoll   "~windowname~"\n"~
								"autoscale "~windowname~" y"~"\n"~
								"winfit    "~windowname~"\n"~
								"colorbar  "~windowname~"\n"~
								"show      "~gatename~" "~main_window.name;
							thisTid.send(cmdline.Command(command, thisTid));									
						}
					}
				}
			}
		}
		static extern(C) void hist2d_projection_x_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			hist2d_projection_xy_activate_callback(self, parameter, user_data, 'x');
		}
		static extern(C) void hist2d_projection_y_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			hist2d_projection_xy_activate_callback(self, parameter, user_data, 'y');
		}


		//// for some reasond this crashes
		//static extern(C) void collapse_all_recursive_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
		//	MainWindow main_window = cast(MainWindow)user_data;
		//	//for (int i = g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel)-1; i>=0; --i) {
		//	for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
		//		GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
		//		if (gtk_tree_list_row_is_expandable(row)) {
		//			gtk_tree_list_row_set_expanded(row,false); 
		//		}
		//	}
		//}

		// define window level actions
		//show_selected = cast(GSimpleAction*)g_simple_action_new("show_selected", null);
		//g_signal_connect(show_selected, "activate", &show_selected_activate_callback, cast(void*)main_window);
		//g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)show_selected);

		show_all_selected = cast(GSimpleAction*)g_simple_action_new("show_all_selected", null);
		g_signal_connect(show_all_selected, "activate", &show_all_selected_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)show_all_selected);

		hide_all_selected = cast(GSimpleAction*)g_simple_action_new("hide_all_selected", null);
		g_signal_connect(hide_all_selected, "activate", &hide_all_selected_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)hide_all_selected);

		reset_all_selected = cast(GSimpleAction*)g_simple_action_new("reset_all_selected", null);
		g_signal_connect(reset_all_selected, "activate", &reset_all_selected_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)reset_all_selected);

		expand_all_recursive = cast(GSimpleAction*)g_simple_action_new("expand_all_recursive", null);
		g_signal_connect(expand_all_recursive, "activate", &expand_all_recursive_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)expand_all_recursive);

		remove_all_selected = cast(GSimpleAction*)g_simple_action_new("remove_all_selected", null);
		g_signal_connect(remove_all_selected, "activate", &remove_all_selected_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)remove_all_selected);

		itemname_to_clipboard = cast(GSimpleAction*)g_simple_action_new("itemname_to_clipboard", null);
		g_signal_connect(itemname_to_clipboard, "activate", &itemname_to_clipboard_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)itemname_to_clipboard);

		hist2d_projection_y = cast(GSimpleAction*)g_simple_action_new("hist2d_projection_y", null);
		g_signal_connect(hist2d_projection_y, "activate", &hist2d_projection_y_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)hist2d_projection_y);

		hist2d_projection_x = cast(GSimpleAction*)g_simple_action_new("hist2d_projection_x", null);
		g_signal_connect(hist2d_projection_x, "activate", &hist2d_projection_x_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)hist2d_projection_x);

		// Background-subtracted 2D->1D projection, same as graphics_gtk.d's
		// own hist2d_projection_bg_xy(xy, n_backgrounds) - one parameterized
		// action for the 4 combinations (x/y times 1/2 backgrounds) instead
		// of 4 separate actions, the target string encoding both as
		// "<axis>_<n_backgrounds>" (e.g. "x_1", "y_2"). See
		// hist2d_projection_bg() below for the actual projection logic.
		project_bg_action = cast(GSimpleAction*)g_simple_action_new("project_bg", g_variant_type_new("s"));
		extern(C) static void project_bg_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			size_t len;
			const(char)* cstr = g_variant_get_string(parameter, &len);
			import std.conv;
			string target = cast(string)(cstr[0..len].idup);
			char xy = target[0];
			int n_backgrounds = target[2..$].to!int;
			hist2d_projection_bg(main_window, xy, n_backgrounds);
		}
		g_signal_connect(project_bg_action, "activate", &project_bg_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)project_bg_action);


		//collapse_all_recursive = cast(GSimpleAction*)g_simple_action_new("collapse_all_recursive", null);
		//g_signal_connect(collapse_all_recursive, "activate", &collapse_all_recursive_activate_callback, cast(void*)main_window);
		//g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)collapse_all_recursive);

		// Interactive chi2/log-likelihood fitting, same as graphics_gtk.d's own
		// create_fitter_*(dragupdate, loglikelihood) family - one parameterized
		// action instead of 12 near-identical GSimpleActions: the menu's
		// "win.fit::chi2_cauchy" / "win.fit::logl_cauchy" style detailed action
		// names (the "::" shorthand sets a plain string target, per
		// g_action_parse_detailed_name()) carry both which functional form and
		// which fit mode through a single string parameter.
		fit_action = cast(GSimpleAction*)g_simple_action_new("fit", g_variant_type_new("s"));
		extern(C) static void fit_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			size_t len;
			const(char)* cstr = g_variant_get_string(parameter, &len);
			import std.conv, std.string;
			string target = cast(string)(cstr[0..len].idup);
			bool loglikelihood = target.startsWith("logl_");
			string suffix = loglikelihood ? target["logl_".length..$] : target["chi2_".length..$];
			switch (suffix) {
				case "cauchy":           create_fitter(main_window, true, loglikelihood, &make_defs_cauchy);           break;
				case "gauss":            create_fitter(main_window, true, loglikelihood, &make_defs_gauss);            break;
				case "two_gaussians":    create_fitter(main_window, true, loglikelihood, &make_defs_two_gaussians);    break;
				case "gauss_parabolic":  create_fitter(main_window, true, loglikelihood, &make_defs_gauss_parabolic);  break;
				case "gex":              create_fitter(main_window, true, loglikelihood, &make_defs_gex);              break;
				case "gauss_tail":       create_fitter(main_window, true, loglikelihood, &make_defs_gauss_tail);       break;
				default: break;
			}
		}
		g_signal_connect(fit_action, "activate", &fit_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)fit_action);

		// Add an x-axis marker on the (single) selected row, same as
		// graphics_gtk.d's own create_marker_submenu entry - see
		// create_marker() below.
		add_marker_action = cast(GSimpleAction*)g_simple_action_new("add_marker", null);
		extern(C) static void add_marker_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			create_marker(main_window);
		}
		g_signal_connect(add_marker_action, "activate", &add_marker_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)add_marker_action);

		// Export the (single) selected Hist1Export/Hist2Export item to a
		// text file, same as graphics_gtk.d's own export_selected() - see
		// export_selected() below.
		export_action = cast(GSimpleAction*)g_simple_action_new("export_selected", null);
		extern(C) static void export_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			export_selected(main_window);
		}
		g_signal_connect(export_action, "activate", &export_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)export_action);

		// Background-fit-and-integrate a peak region of the (single)
		// selected FitDataSource, same as graphics_gtk.d's own
		// integrate_bg_xy(functype) - one parameterized action for the 3
		// constant/linear/quadratic-bg entries instead of 3 separate
		// actions, same pattern as fit_action/project_bg_action above.
		// See integrate_bg() below.
		integrate_action = cast(GSimpleAction*)g_simple_action_new("integrate", g_variant_type_new("s"));
		extern(C) static void integrate_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			size_t len;
			const(char)* cstr = g_variant_get_string(parameter, &len);
			string functype = cast(string)(cstr[0..len].idup);
			integrate_bg(main_window, functype);
		}
		g_signal_connect(integrate_action, "activate", &integrate_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)integrate_action);

		// Opens a PropertiesWindow (one per selected item) for every
		// selected item that has one, same as graphics_gtk.d's own
		// open_properties_for_selected() - see below.
		properties_action = cast(GSimpleAction*)g_simple_action_new("properties", null);
		extern(C) static void properties_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			open_properties_for_selected(main_window);
		}
		g_signal_connect(properties_action, "activate", &properties_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)properties_action);

		// Opens a new window showing only the selected items, same as
		// graphics_gtk.d's own show_selected_in_new_window() - see below.
		show_in_new_window_action = cast(GSimpleAction*)g_simple_action_new("show_in_new_window", null);
		extern(C) static void show_in_new_window_action_activate_callback(GSimpleAction* self, GVariant* parameter, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;
			show_selected_in_new_window(main_window);
		}
		g_signal_connect(show_in_new_window_action, "activate", &show_in_new_window_action_activate_callback, cast(void*)main_window);
		g_action_map_add_action(cast(GActionMap*)main_window.window, cast(GAction*)show_in_new_window_action);

		// build the popup menu contents
		menu = cast(GMenu*)g_menu_new();
		//g_menu_append(menu, "show only selected","win.show_selected");
		g_menu_append(menu, "show selected",     "win.show_all_selected");
		g_menu_append(menu, "hide selected",     "win.hide_all_selected");
		g_menu_append(menu, "reset selected",    "win.reset_all_selected");
		g_menu_append(menu, "expand all",        "win.expand_all_recursive");
		g_menu_append(menu, "remove selected",   "win.remove_all_selected");
		g_menu_append(menu, "copy to clipboard", "win.itemname_to_clipboard");

		{
			GMenu* projection_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(projection_submenu, "project y",                   "win.hist2d_projection_y");
			g_menu_append(projection_submenu, "project x",                   "win.hist2d_projection_x");
			g_menu_append(projection_submenu, "project y w/ 1 background",   "win.project_bg::y_1");
			g_menu_append(projection_submenu, "project y w/ 2 backgrounds",  "win.project_bg::y_2");
			g_menu_append(projection_submenu, "project x w/ 1 background",   "win.project_bg::x_1");
			g_menu_append(projection_submenu, "project x w/ 2 backgrounds",  "win.project_bg::x_2");
			g_menu_append_submenu(menu, "projection", cast(GMenuModel*)projection_submenu);

			GMenu* chi2_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(chi2_submenu, "cauchy linear-bg",                       "win.fit::chi2_cauchy");
			g_menu_append(chi2_submenu, "gauss linear-bg",                        "win.fit::chi2_gauss");
			g_menu_append(chi2_submenu, "two gaussians linear-bg",                "win.fit::chi2_two_gaussians");
			g_menu_append(chi2_submenu, "gauss quadratic-bg",                     "win.fit::chi2_gauss_parabolic");
			g_menu_append(chi2_submenu, "gaussian-folded exponential linear-bg",  "win.fit::chi2_gex");
			g_menu_append(chi2_submenu, "gauss with exponential tail linear-bg",  "win.fit::chi2_gauss_tail");
			g_menu_append_submenu(menu, "chi^2 fit", cast(GMenuModel*)chi2_submenu);

			GMenu* logl_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(logl_submenu, "cauchy linear-bg",                       "win.fit::logl_cauchy");
			g_menu_append(logl_submenu, "gauss linear-bg",                        "win.fit::logl_gauss");
			g_menu_append(logl_submenu, "two gaussians linear-bg",                "win.fit::logl_two_gaussians");
			g_menu_append(logl_submenu, "gauss quadratic-bg",                     "win.fit::logl_gauss_parabolic");
			g_menu_append(logl_submenu, "gaussian-folded exponential linear-bg",  "win.fit::logl_gex");
			g_menu_append(logl_submenu, "gauss with exponential tail linear-bg",  "win.fit::logl_gauss_tail");
			g_menu_append_submenu(menu, "log-L fit", cast(GMenuModel*)logl_submenu);
		}

		//g_menu_append(menu, "collapse all",    "win.collapse_all_recursive");
		popup = cast(GtkPopoverMenu*)gtk_popover_menu_new_from_model(cast(GMenuModel*)menu);

		// create the gesture that makes the popup appear
		right_click = cast(GtkGestureClick*)gtk_gesture_click_new();
		gtk_widget_set_parent(cast(GtkWidget*)popup, cast(GtkWidget*)col_view);		
		gtk_gesture_single_set_button(cast(GtkGestureSingle*)right_click, GdkButton.SECONDARY);
		extern(C) static void col_view_right_click_callback(GtkGestureClick* self, int nPress,
		                                                    gdouble x, gdouble y, gpointer user_data) {
			MainWindow main_window = cast(MainWindow)user_data;

			// Select the row under the cursor before opening the popup, so the
			// popup menu (fitting, show/hide/remove, projection, ...) acts on
			// the item actually right-clicked instead of on a possibly
			// unrelated, previously-selected item - same fix
			// graphics_gtk.d's own ItemView right-click handler already has.
			// Leave the selection untouched if the clicked row is already
			// part of a (possibly multi-row) selection, so right-clicking
			// inside an existing multi-selection still allows batch actions
			// on all of it. gtk_widget_pick() finds whatever descendant
			// widget (checkbutton/label/box) sits at (x,y); walk up to the
			// GtkTreeExpander wrapping it (the widget bound in
			// signal_list_item_factory_setup()/_bind() above) to get back
			// to its GtkTreeListRow, whose position is exactly the index
			// selection_model (wrapping the same GtkTreeListModel) expects.
			GtkWidget* picked = gtk_widget_pick(cast(GtkWidget*)main_window.item_view.col_view, x, y, GTK_PICK_DEFAULT);
			GtkWidget* w = picked;
			while (w !is null && !GTK_IS_TREE_EXPANDER(w)) w = gtk_widget_get_parent(w);
			if (w !is null) {
				auto row = gtk_tree_expander_get_list_row(cast(GtkTreeExpander*)w);
				if (row !is null) {
					auto position = gtk_tree_list_row_get_position(row);
					auto selection_model = cast(GtkSelectionModel*)main_window.item_view.selection_model;
					if (!gtk_selection_model_is_selected(selection_model, position)) {
						gtk_selection_model_unselect_all(selection_model);
						gtk_selection_model_select_item(selection_model, position, true);
					}
				}
			}

			rebuild_popup_menu(main_window);
			gtk_widget_set_visible(cast(GtkWidget*)main_window.item_view.popup, true);
			auto rect = GdkRectangle(cast(int)x, cast(int)y, 4,4);
			gtk_popover_set_pointing_to(cast(GtkPopover*)main_window.item_view.popup, &rect);
			gtk_popover_set_has_arrow(cast(GtkPopover*)main_window.item_view.popup, false);
			gtk_popover_set_position(cast(GtkPopover*)main_window.item_view.popup, GTK_POS_BOTTOM );
		}
		g_signal_connect(right_click, "pressed", &col_view_right_click_callback, cast(void*)main_window);
		// connect the gesture to the col_view widget
		gtk_widget_add_controller(cast(GtkWidget*)col_view, cast(GtkEventController*)right_click);

		// apply whatever filter bar state a just-loaded session may have persisted
		// (the unfiltered string_list built further above predates the filter bar
		// widgets even existing, so this is the first point it can be applied)
		recompute_filter_visibility();

	}

	// --- interactive chi2/log-L fitting, ported from graphics_gtk.d's own
	// create_fitter_cauchy/_gauss/_two_gaussians/_gauss_parabolic/
	// _gaussian_folded_exponential/_gauss_with_tail. Each of those was
	// identical boilerplate (find the selected FitDataSource item(s),
	// pick a free "_chi2fit_N"/"_logLfit_N" name, derive default
	// parameter guesses from the canvas' current view, then send a
	// "gate1d ... \n funct ... \n show ... \n show ..." command through
	// the same console-command path hist2d_projection_xy_activate_callback
	// above already uses) wrapped around 4 strings (the function
	// definition, its parameter guesses, its draggable-handle mapping,
	// and its result-field definitions) that differ per functional
	// form - factored out here as make_defs_*() below instead of
	// repeating the boilerplate 6 times.
	struct FitDefs { string funcdef, paramdef, handledef, resultdef; }

	static FitDefs make_defs_cauchy(double left, double right, double top, double bottom) {
		import std.conv : to;
		double A  = (top-bottom)/2;
		double s  = (right-left)/8;
		double a  = bottom+A/4;
		double b  = 0;
		double x0 = 0.5*(left+right);
		return FitDefs(
			"A*cauchy(x-x0,s)/cauchy(s,s)+a+b*(x-x0) ",
			"[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ",
			"[x0,a]([s,A])",
			"[\"counts=A/cauchy(s,s)/binwidth\",\"area=A/cauchy(s,s)\",\"FWHM=s*2\",\"pos=x0\"]");
	}
	static FitDefs make_defs_gauss(double left, double right, double top, double bottom) {
		import std.conv : to;
		double A  = (top-bottom)/2;
		double s  = (right-left)/8;
		double a  = bottom+A/4;
		double b  = 0;
		double x0 = 0.5*(left+right);
		return FitDefs(
			"A*gauss(x-x0,s)/gauss(s,s)+a+b*(x-x0) ",
			"[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ",
			"[x0,a]([s,A])",
			"[\"counts=A/gauss(s,s)/binwidth\",\"area=A/gauss(s,s)\",\"sigma=s\",\"FWHM=s*2.35482\",\"pos=x0\"]");
	}
	static FitDefs make_defs_two_gaussians(double left, double right, double top, double bottom) {
		import std.conv : to;
		double A  = (top-bottom)/2;
		double s0 = (right-left)/8;
		double x0 = 0.5*(left+right)-s0;
		double B  = (top-bottom)/2;
		double s1 = (right-left)/8;
		double x1 = 2*s1;
		double a  = bottom+A/4;
		double b  = 0;
		return FitDefs(
			"A*gauss(x-x0,s0)/gauss(s0,s0)+B*gauss(x-x1-x0,s1)/gauss(s1,s1)+a+(x-x0)*b/x1 ",
			"[\"A=" ~ A.to!string ~ "\",\"s0=" ~ s0.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"B=" ~ B.to!string ~ "\",\"s1=" ~ s1.to!string ~ "\",\"x1=" ~ x1.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ",
			"[x0,a]([s0,A][x1,b]([s1,B]))",
			"[\"counts0=A/gauss(s0,s0)/binwidth\",\"counts1=B/gauss(s1,s1)/binwidth\",\"sigma0=s0\",\"sigma1=s1\",\"pos0=x0\",\"pos1=x0+x1\"]");
	}
	static FitDefs make_defs_gauss_parabolic(double left, double right, double top, double bottom) {
		import std.conv : to;
		double A  = (top-bottom)/2;
		double s  = (right-left)/8;
		double a  = bottom+A/4;
		double b  = 0;
		double c  = 0;
		double x0 = 0.5*(left+right);
		return FitDefs(
			"A*gauss(x-x0,s)/gauss(s,s)+a+b*(x-x0)+c*(x-x0)*(x-x0)",
			"[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\",\"c=" ~ c.to!string ~ "\"] ",
			"[x0,a]([s,A])",
			"[\"counts=A/gauss(s,s)/binwidth\",\"area=A/gauss(s,s)\",\"sigma=s\",\"FWHM=s*2.35482\",\"pos=x0\"]");
	}
	static FitDefs make_defs_gex(double left, double right, double top, double bottom) {
		import std.conv : to;
		double A  = (top-bottom)/4;
		double s  = -1*(right-left)/8;
		double t  = -s*2;
		double a  = bottom+A/4;
		double b  = 0;
		double x0 = 0.5*(left+right);
		return FitDefs(
			"A*gex(x-x0,s,t)/gex(t,s,t)+a+b*(x-x0)/s",
			"[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"t=" ~ t.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ",
			"[x0,a]([t,A][s,b])",
			"[\"counts=A/gex(t,s,t)/binwidth\",\"area=A/gex(t,s,t)\",\"sigma=s\",\"tau=t\",\"pos=x0\"]");
	}
	static FitDefs make_defs_gauss_tail(double left, double right, double top, double bottom) {
		import std.conv : to;
		double A  = (top-bottom)/4;
		double B  = (top-bottom)/4;
		double s  = -1*(right-left)/8;
		double t  = -s*2;
		double a  = bottom+A/4;
		double b  = 0;
		double x0 = 0.5*(left+right);
		return FitDefs(
			"A*gauss(x-x0,s)/gauss(s,s)+B*gex(x-x0,s,t)/gex(t,s,t)+a+b*(x-x0)",
			"[\"A=" ~ A.to!string ~ "\",\"B=" ~ B.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"t=" ~ t.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ",
			"[x0,a]([s,A][t,B])",
			"[\"counts=(A/gauss(s,s)+B/gex(t,s,t))/binwidth\",\"area=A/gauss(s,s)+B/gex(t,s,t)\",\"sigma=s\",\"FWHM=s*2.35482\",\"tau=t\",\"pos=x0\"]");
	}

	static void create_fitter(MainWindow main_window, bool dragupdate, bool loglikelihood,
	                           FitDefs function(double,double,double,double) make_defs)
	{
		import fairy, ui, cmdline, histogram, gate, functions;
		import std.conv, std.algorithm, std.stdio, std.math;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix
			if (!session.items.byKey.canFind(fullname)) continue;
			auto source = cast(FitDataSource)session.items[fullname].item;
			if (source is null) continue;

			string fitname;
			for (int k = 0;; ++k) {
				fitname = (loglikelihood?"_logLfit_":"_chi2fit_") ~ k.to!string;
				if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
				if (k > 10) { writeln("something went wrong finding a fitter name"); return; }
			}
			auto gatename = fullname ~ fitname ~ "/gate";
			auto funcname = fullname ~ fitname ~ "/function";

			auto left  = main_window.canvas.transform[0].min;
			auto right = main_window.canvas.transform[0].max;
			auto w = right-left;
			left += 3*w/8;
			right -= 3*w/8;
			if (main_window.canvas.transform[0].logscale) { left = exp(left); right = exp(right); }
			auto bottom = main_window.canvas.transform[1].min;
			auto top    = main_window.canvas.transform[1].max;
			if (main_window.canvas.transform[1].logscale) { top = exp(top); bottom = exp(bottom); }

			auto defs = make_defs(left, right, top, bottom);
			string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~ " " ~ (loglikelihood?"true":"false");
			string command =
				"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
				"funct "~funcname~" "~defs.funcdef~" "~defs.paramdef~" "~defs.handledef~" "~fullname~" [\""~gatename~"\"] "~defs.resultdef~" "~dragupdate_and_loglikelihood~"\n"~
				"show      "~gatename~" "~main_window.name~"\n"~
				"show      "~funcname~" "~main_window.name;
			writeln(command);
			thisTid.send(cmdline.Command(command, thisTid));
		}
	}

	// Rebuilds the right-click popup menu from the current selection,
	// ported from graphics_gtk.d's own rebuild_popup_menu(): fitting only
	// makes sense if at least one selected item is a FitDataSource (the
	// same check create_fitter() itself does per item before acting), and
	// 2D projection only for a single selected row that is a
	// Hist2ProjectionSource with projection_data_ready() (multi-selecting
	// projection targets would otherwise create a batch of x- and
	// y-projections rather than the one entry that was actually clicked).
	// The always-applicable entries (show/hide/reset/expand/remove/copy)
	// stay unconditional, same as graphics_gtk.d, since they already
	// degrade gracefully for any selection or item type. Called right
	// before each popup, after the selection has been fixed up to match
	// the row that was right-clicked - see col_view_right_click_callback
	// above.
	static void rebuild_popup_menu(MainWindow main_window)
	{
		import fairy, functions, histogram;
		import std.conv;
		bool any_fit_source = false;
		bool any_projection_source = false;
		bool any_exportable = false;
		int n_selected = 0;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			++n_selected;
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix
			auto item_ptr = fullname in session.items;
			if (item_ptr is null) continue;
			if (cast(FitDataSource)item_ptr.item !is null) any_fit_source = true;
			auto proj = cast(Hist2ProjectionSource)item_ptr.item;
			if (proj !is null && proj.projection_data_ready()) any_projection_source = true;
			if (cast(Hist1Export)item_ptr.item !is null || cast(Hist2Export)item_ptr.item !is null) any_exportable = true;
		}
		bool single_selected = (n_selected == 1);

		GMenu* menu = cast(GMenu*)g_menu_new();
		if (single_selected) {
			GMenu* add_marker_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(add_marker_submenu, "x-marker", "win.add_marker");
			g_menu_append_submenu(menu, "add marker", cast(GMenuModel*)add_marker_submenu);
		}
		g_menu_append(menu, "show selected",       "win.show_all_selected");
		g_menu_append(menu, "show in new window",  "win.show_in_new_window");
		g_menu_append(menu, "hide selected",       "win.hide_all_selected");
		g_menu_append(menu, "reset selected",      "win.reset_all_selected");
		g_menu_append(menu, "expand all",          "win.expand_all_recursive");
		g_menu_append(menu, "remove selected",     "win.remove_all_selected");
		g_menu_append(menu, "copy to clipboard",   "win.itemname_to_clipboard");
		g_menu_append(menu, "properties",          "win.properties");

		if (single_selected && any_exportable) {
			g_menu_append(menu, "export", "win.export_selected");
		}

		if (single_selected && any_projection_source) {
			GMenu* projection_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(projection_submenu, "project y",                   "win.hist2d_projection_y");
			g_menu_append(projection_submenu, "project x",                   "win.hist2d_projection_x");
			g_menu_append(projection_submenu, "project y w/ 1 background",   "win.project_bg::y_1");
			g_menu_append(projection_submenu, "project y w/ 2 backgrounds",  "win.project_bg::y_2");
			g_menu_append(projection_submenu, "project x w/ 1 background",   "win.project_bg::x_1");
			g_menu_append(projection_submenu, "project x w/ 2 backgrounds",  "win.project_bg::x_2");
			g_menu_append_submenu(menu, "projection", cast(GMenuModel*)projection_submenu);
		}

		if (single_selected && any_fit_source) {
			GMenu* integrate_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(integrate_submenu, "constant-bg",  "win.integrate::constant");
			g_menu_append(integrate_submenu, "linear-bg",    "win.integrate::linear");
			g_menu_append(integrate_submenu, "quadratic-bg", "win.integrate::quadratic");
			g_menu_append_submenu(menu, "integrate", cast(GMenuModel*)integrate_submenu);
		}

		if (any_fit_source) {
			GMenu* chi2_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(chi2_submenu, "cauchy linear-bg",                       "win.fit::chi2_cauchy");
			g_menu_append(chi2_submenu, "gauss linear-bg",                        "win.fit::chi2_gauss");
			g_menu_append(chi2_submenu, "two gaussians linear-bg",                "win.fit::chi2_two_gaussians");
			g_menu_append(chi2_submenu, "gauss quadratic-bg",                     "win.fit::chi2_gauss_parabolic");
			g_menu_append(chi2_submenu, "gaussian-folded exponential linear-bg",  "win.fit::chi2_gex");
			g_menu_append(chi2_submenu, "gauss with exponential tail linear-bg",  "win.fit::chi2_gauss_tail");
			g_menu_append_submenu(menu, "chi^2 fit", cast(GMenuModel*)chi2_submenu);

			GMenu* logl_submenu = cast(GMenu*)g_menu_new();
			g_menu_append(logl_submenu, "cauchy linear-bg",                       "win.fit::logl_cauchy");
			g_menu_append(logl_submenu, "gauss linear-bg",                        "win.fit::logl_gauss");
			g_menu_append(logl_submenu, "two gaussians linear-bg",                "win.fit::logl_two_gaussians");
			g_menu_append(logl_submenu, "gauss quadratic-bg",                     "win.fit::logl_gauss_parabolic");
			g_menu_append(logl_submenu, "gaussian-folded exponential linear-bg",  "win.fit::logl_gex");
			g_menu_append(logl_submenu, "gauss with exponential tail linear-bg",  "win.fit::logl_gauss_tail");
			g_menu_append_submenu(menu, "log-L fit", cast(GMenuModel*)logl_submenu);
		}

		main_window.item_view.menu = menu;
		gtk_popover_menu_set_menu_model(main_window.item_view.popup, cast(GMenuModel*)menu);
	}

	// Opens a PropertiesWindow (one per selected item) for every selected
	// item that has one, ported from graphics_gtk.d's own
	// open_properties_for_selected(). Always shown in the popup menu
	// (see rebuild_popup_menu() above) - PropertiesWindow itself falls
	// back to a "(this item has no editable properties)" label for an
	// item with none, same as graphics_gtk.d.
	static void open_properties_for_selected(MainWindow main_window)
	{
		import fairy;
		import std.conv, std.algorithm;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix
			if (!session.items.byKey.canFind(fullname)) continue;
			new PropertiesWindow(main_window.application, session.items[fullname].item, fullname);
		}
	}

	// Creates a new window showing only the selected items, ported from
	// graphics_gtk.d's own show_selected_in_new_window().
	static void show_selected_in_new_window(MainWindow main_window)
	{
		import fairy, ui;
		import std.conv;
		string[] names;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			names ~= fullname[6..$]; // strip the "fairy/" root prefix
		}
		if (names.length == 0) return;

		string window_name;
		// same naming scheme as the "new window" action (win.new_window)
		for (int i = 0; i < 100; ++i) {
			try {
				auto candidate = "window" ~ i.to!string;
				ui.win(candidate);
				window_name = candidate;
				break;
			} catch (Exception e) {
				// window with this name was probably already present
			}
		}
		if (window_name is null) return;

		foreach(name; names) {
			try {
				ui.show(name, window_name, "true", false);
			} catch (Exception e) {
				import std.stdio;
				writeln("cannot show " ~ name ~ ": " ~ e.msg);
			}
		}
		ui.update_window_gui(window_name, true);
	}

	// Creates an x-axis marker (a draggable Value item) on the first
	// selected row, ported from graphics_gtk.d's own create_marker_submenu
	// entry. The menu only ever shows this for a single selected row (see
	// rebuild_popup_menu() above), but the break below matches
	// graphics_gtk.d's own handler regardless.
	static void create_marker(MainWindow main_window)
	{
		import fairy, ui;
		import std.conv, std.algorithm;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix

			string markername;
			for (int k = 0; k < 100; ++k) {
				markername = fullname~"/marker"~k.to!string;
				if (!session.items.byKey.canFind(markername)) break;
			}
			auto left  = main_window.canvas.transform[0].min;
			auto right = main_window.canvas.transform[0].max;
			ui.value(markername, 0.5*(left+right), 'x', markername);

			// Make the new marker immediately visible in the tree, instead of
			// relying solely on addItem()'s own debounced refresh (up to
			// 250ms late, or a no-op if this parent row's lazily-created
			// child list was already built before the marker existed and
			// never gets touched again on its own) - and expand the parent
			// row so the user isn't left hunting for a newly-appeared,
			// still-collapsed expander arrow.
			auto node = main_window.item_view.root_node.find_node("fairy/"~fullname);
			if (node !is null) node.expanded = true;
			main_window.item_view.recompute_filter_visibility();
			break;
		}
	}

	// Carries the (single) selected item's name and whether it's a
	// Hist1Export (vs. Hist2Export) across the async gap between opening
	// the "export" file-save dialog and its "response" signal - see
	// export_selected() below.
	class ExportContext {
		string fullname;
		bool is_hist1;
		this(string fullname_, bool is_hist1_) { fullname = fullname_; is_hist1 = is_hist1_; }
	}

	// Opens a "save as" dialog for the (single, see rebuild_popup_menu()'s
	// any_exportable gating) selected item that is a Hist1Export or
	// Hist2Export, then runs ui.hist1export()/hist2export() on the chosen
	// filename - ported from graphics_gtk.d's own export_selected().
	static void export_selected(MainWindow main_window)
	{
		import fairy, histogram;
		import std.conv, std.algorithm, std.array;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix
			auto item_ptr = fullname in session.items;
			if (item_ptr is null) continue;
			auto h1 = cast(Hist1Export)item_ptr.item;
			auto h2 = cast(Hist2Export)item_ptr.item;
			if (h1 is null && h2 is null) continue;

			GtkWidget* dialog = gtk_file_chooser_dialog_new(("export " ~ fullname).toStringz, main_window.window,
				GTK_FILE_CHOOSER_ACTION_SAVE, "Save", GTK_RESPONSE_ACCEPT, null);
			gtk_file_chooser_set_create_folders(cast(GtkFileChooser*)dialog, true);
			gtk_file_chooser_set_current_name(cast(GtkFileChooser*)dialog, (fullname.split('/').back ~ ".dat").toStringz);

			extern(C) static void export_dialog_response_callback(GtkDialog* dialog, int response, gpointer user_data) {
				auto ctx = cast(ExportContext)user_data;
				if (response == GTK_RESPONSE_ACCEPT) {
					auto chooser = cast(GtkFileChooser*)dialog;
					GFile* file = gtk_file_chooser_get_file(chooser);
					import std.conv, std.file, std.string;
					string filename = g_file_get_path(file).to!string;
					g_object_unref(file);
					// a chosen path under cwd is kept relative, so the exported file
					// doesn't end up nested under a top-level "/" folder if ever
					// re-imported into the item view.
					filename = filename.chompPrefix(getcwd()~"/");
					import fairy, ui, std.stdio;
					if (fairy.session.items.byKey.canFind(ctx.fullname)) {
						try {
							if (ctx.is_hist1) ui.hist1export(ctx.fullname, filename);
							else              ui.hist2export(ctx.fullname, filename);
						} catch (Exception e) {
							writeln("export failed for ", ctx.fullname, ": ", e.msg);
						}
					}
				}
				gtk_window_destroy(cast(GtkWindow*)dialog);
			}
			auto ctx = new ExportContext(fullname, h1 !is null);
			gtk_window_present(cast(GtkWindow*)dialog);
			g_signal_connect(dialog, "response", &export_dialog_response_callback, cast(void*)ctx);
			break; // only reachable with exactly one exportable item selected, see rebuild_popup_menu()
		}
	}

	// Creates a peak gate + 2 background gates (positioned exactly like
	// hist2d_projection_bg()'s own n_backgrounds==2 case, but always along
	// x since this works on a 1D FitDataSource, not a 2D histogram -
	// there's only one axis), a background-fit Function of the given shape
	// (no handles, start parameters 1/0/0 for the constant/linear/
	// quadratic coefficients), and a Hist1Integral tying them together,
	// then shows all of it in the *current* window - ported from
	// graphics_gtk.d's own integrate_bg_xy(functype).
	static void integrate_bg(MainWindow main_window, string functype)
	{
		import fairy, ui, cmdline, histogram, gate, functions;
		import std.conv, std.algorithm, std.array, std.math;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix
			if (!session.items.byKey.canFind(fullname)) continue;
			auto source = cast(FitDataSource)session.items[fullname].item;
			if (source is null) continue;

			string fitname;
			for (int k = 0;; ++k) {
				fitname = "_integral_" ~ functype ~ "_" ~ k.to!string;
				if (!(fullname~fitname~"/peak" in session.items)) break;
			}
			auto peak_gatename = fullname ~ fitname ~ "/peak";
			auto bgname1       = fullname ~ fitname ~ "/bg1";
			auto bgname2       = fullname ~ fitname ~ "/bg2";
			auto funcname      = fullname ~ fitname ~ "/function";
			auto integname     = fullname ~ fitname ~ "/integral";

			auto left  = main_window.canvas.transform[0].min;
			auto right = main_window.canvas.transform[0].max;
			auto w = right-left;
			left += 3*w/8;
			right -= 3*w/8;
			if (main_window.canvas.transform[0].logscale) { left = exp(left); right = exp(right); }
			double width = right-left;
			double gap = width/4;

			string function_definition, parameter_definition;
			if (functype == "constant") {
				// "+0*x" (not a bare "a") so "x" is still a registered parameter -
				// Function.fit() looks up its index unconditionally, and would throw
				// if "x" never appeared in the expression at all. The literal 0
				// coefficient (not a fit parameter) keeps the function genuinely
				// constant.
				function_definition = "a+0*x";
				parameter_definition = "[\"a=1\"]";
			} else if (functype == "linear") {
				function_definition = "a+b*x";
				parameter_definition = "[\"a=1\",\"b=0\"]";
			} else { // quadratic
				function_definition = "a+b*x+c*x*x";
				parameter_definition = "[\"a=1\",\"b=0\",\"c=0\"]";
			}

			string command =
				"gate1d "~peak_gatename~" "~left.to!string~" "~right.to!string~" x false\n"~
				"gate1d "~bgname1~" "~(left-gap-width).to!string~" "~(left-gap).to!string~" x true\n"~
				"gate1d "~bgname2~" "~(right+gap).to!string~" "~(right+gap+width).to!string~" x true\n"~
				"funct "~funcname~" "~function_definition~" "~parameter_definition~"\n"~
				"hist1integral "~integname~" "~fullname~" "~funcname~" "~peak_gatename~" [\""~bgname1~"\",\""~bgname2~"\"]\n"~
				"show      "~peak_gatename~" "~main_window.name ~ "\n" ~
				"show      "~bgname1~" "~main_window.name ~ "\n" ~
				"show      "~bgname2~" "~main_window.name ~ "\n" ~
				"show      "~funcname~" "~main_window.name ~ "\n" ~
				"show      "~integname~" "~main_window.name;
			thisTid.send(cmdline.Command(command, thisTid));
		}
	}

	// Background-subtracted 2D->1D projection, ported from graphics_gtk.d's
	// own hist2d_projection_bg_xy(xy, n_backgrounds). Like the plain
	// hist2d_projection_xy_activate_callback() above, but also creates
	// n_backgrounds (1 or 2) same-width 1D gates adjacent to the peak gate
	// along the same axis - one on the "far" side for n_backgrounds==1, one
	// on each side for n_backgrounds==2 - and creates a Hist2ProjectionBg
	// instead of a plain Hist2Projection. Gates placed this way may end up
	// partially or fully outside the histogram's range (e.g. if the peak
	// sits near an edge); Hist2ProjectionBg already handles that gracefully,
	// so no extra care is needed here.
	static void hist2d_projection_bg(MainWindow main_window, char xy, int n_backgrounds)
	{
		import fairy, ui, cmdline, histogram, gate;
		import std.conv, std.algorithm, std.array, std.math;
		for (int i = 0; i < g_list_model_get_n_items(cast(GListModel*)main_window.item_view.treelistmodel); ++i) {
			GtkTreeListRow* row = gtk_tree_list_model_get_row(main_window.item_view.treelistmodel, i);
			if (!gtk_selection_model_is_selected(cast(GtkSelectionModel*)main_window.item_view.selection_model, i)) continue;
			auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(row);
			const char* str = gtk_string_object_get_string(str_obj);
			auto fullname = str.to!string;
			fullname = fullname[6..$]; // strip the "fairy/" root prefix
			if (!session.items.byKey.canFind(fullname)) continue;
			auto source = cast(Hist2ProjectionSource)session.items[fullname].item;
			if (source is null || !source.projection_data_ready()) continue;

			auto peak_gatename = fullname ~ "/"~xy~"_peak_gate";
			auto projname      = fullname ~ "/"~xy~"_projection_bg";
			int dim = (xy=='x')?1:0;
			auto left  = main_window.canvas.transform[dim].min;
			auto right = main_window.canvas.transform[dim].max;
			auto w = right-left;
			left += 3*w/8;
			right -= 3*w/8;
			if (main_window.canvas.transform[dim].logscale) { left = exp(left); right = exp(right); }
			double width = right-left;
			// a visible gap between the peak and each background region, so their default
			// placement doesn't look like one contiguous region - a quarter of the peak's
			// own width reads clearly without pushing the backgrounds too far out.
			double gap = width/4;
			char gate_direction = (xy=='x')?'y':'x';

			string windowname;
			foreach(n; 0..100) {
				windowname = "projection"~n.to!string;
				if ((windowname in Gtk4NativeGui.main_windows) is null) break;
			}

			string[] bg_gatenames;
			string command = "gate1d "~peak_gatename~" "~left.to!string~" "~right.to!string~" "~gate_direction~" false\n";
			if (n_backgrounds == 1) {
				auto bgname = fullname ~ "/"~xy~"_bg_gate";
				command ~= "gate1d "~bgname~" "~(right+gap).to!string~" "~(right+gap+width).to!string~" "~gate_direction~" true\n";
				bg_gatenames = [bgname];
			} else {
				auto bgname1 = fullname ~ "/"~xy~"_bg_gate1";
				auto bgname2 = fullname ~ "/"~xy~"_bg_gate2";
				command ~= "gate1d "~bgname1~" "~(left-gap-width).to!string~" "~(left-gap).to!string~" "~gate_direction~" true\n";
				command ~= "gate1d "~bgname2~" "~(right+gap).to!string~" "~(right+gap+width).to!string~" "~gate_direction~" true\n";
				bg_gatenames = [bgname1, bgname2];
			}
			string bg_array = "[\""~std.array.join(bg_gatenames, "\",\"")~"\"]";
			string command2 =
				"hist2projector_bg "~projname~" "~fullname~" "~peak_gatename~" "~bg_array~"\n"~
				"win       "~windowname~"\n"~
				"show      "~projname~" "~windowname~"\n"~
				"winfastpoll   "~windowname~"\n"~
				"autoscale "~windowname~" y"~"\n"~
				"winfit    "~windowname~"\n"~
				"colorbar  "~windowname~"\n"~
				"show      "~peak_gatename~" "~main_window.name;
			foreach(bgname; bg_gatenames) command2 ~= "\nshow      "~bgname~" "~main_window.name;
			thisTid.send(cmdline.Command(command~command2, thisTid));
		}
	}

	static extern(C) GListModel* treelist_listmodel_create(void* item, void* user_data)
	{
		MainWindow main_window = cast(MainWindow)user_data;
		Tree* root_node = main_window.item_view.root_node;

		// extract fullname (stored as string_object inside of item)
		auto str_obj = cast(GtkStringObject*)(item);
		import std.conv;
		auto str = gtk_string_object_get_string(str_obj).to!string;

		// prepare the new string_list
		GtkStringList* string_list = gtk_string_list_new(null); // this implements GListModel
		auto node = root_node.find_node(str);
		if (node !is null) {
			import std.array, std.algorithm;
			foreach(child_name; (*node).children.byKey.array.sort) {
				if (node.children[child_name].filtered_out) continue;
				gtk_string_list_append(string_list, node.children[child_name].fullname.toStringz);
			}
		}
		return cast(GListModel*)string_list;
	}

	extern(C) static void signal_list_item_factory_setup(GtkSignalListItemFactory* self, GObject* object, gpointer user_data) 
	{
		import std.stdio;
		//writeln("setup");
		MainWindow main_window = cast(MainWindow)user_data;
		auto expander = gtk_tree_expander_new();
		auto checkbutton = gtk_check_button_new();
		auto label = gtk_label_new(null);
		auto box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
		gtk_box_append(cast(GtkBox*)box, checkbutton);
		gtk_box_append(cast(GtkBox*)box, label);
		gtk_tree_expander_set_child(cast(GtkTreeExpander*)expander, box);
		gtk_tree_expander_set_hide_expander(cast(GtkTreeExpander*)expander, false);
		gtk_list_item_set_child((cast(GtkListItem*)object), expander);
	}
	extern(C) static void signal_list_item_factory_teardown(GtkSignalListItemFactory* self, GObject* object, gpointer user_data) 
	{
		import std.stdio;
		//writeln("teardown");
		MainWindow main_window = cast(MainWindow)user_data;
		gtk_list_item_set_child((cast(GtkListItem*)object), null);
	}

	class TreeViewRowData {
		MainWindow main_window;
		string fullname;
		GtkCheckButton* checkbutton;
		ulong signal_checked;
		this(MainWindow window, string itemname, GtkCheckButton* ckbutton) {
			main_window = window;
			fullname = itemname;
			checkbutton = ckbutton;
		}
	}
	TreeViewRowData[GtkListItem*] treeview_row_data;

	void sync_with_canvas(CanvasProperties *canvas) {
		foreach(list_item, ref rowdata; treeview_row_data) {
			import std.algorithm;
			string itemname = rowdata.fullname[6..$];
			bool do_check;
			if (session.items.byKey.canFind(itemname)) {
				// A row can be BOTH an item and a folder (e.g. a Hist2 that
				// also has gate/projection items nested under it) -
				// graphics_gtk.d's own fix_parent_checkboxes() only ever
				// aggregates a parent's checkbox from its children when the
				// parent is NOT itself an item, for exactly this reason:
				// this row's own shown state is independent of its
				// children's, so reflect only that, never an aggregate.
				do_check = main_window.canvas.itemnames.canFind(itemname);
			} else {
				string item_name = itemname~'/';
				// set of all children of fullname in session
				auto n_in_session = session.items.byKey.filter!(n=>n.startsWith(item_name)).count;
				// set of all children of fullname in canvas
				auto n_in_canvas = main_window.canvas.itemnames.filter!(n=>n.startsWith(item_name)).count;
				do_check = (n_in_canvas > 0 && n_in_canvas == n_in_session);
			}
			g_signal_handler_disconnect(cast(GObject*)rowdata.checkbutton, rowdata.signal_checked);
			gtk_check_button_set_active(rowdata.checkbutton, do_check);
			rowdata.signal_checked = g_signal_connect(rowdata.checkbutton, "toggled", &tree_view_checkbutton_toggle, cast(void*)rowdata);


			//if (canvas.itemnames.canFind(rowdata.fullname[6..$])) {
			//	gtk_check_button_set_active(rowdata.checkbutton, true);
			//} else {
			//	gtk_check_button_set_active(rowdata.checkbutton, false);
			//}
		}
		recompute_filter_visibility(); // the "shown" filter depends on canvas.itemnames, which may have just changed
	}

	extern(C) static void tree_view_checkbutton_toggle(GtkCheckButton* self, gpointer user_data) {
		import fairy,ui, std.algorithm;
		TreeViewRowData data = cast(TreeViewRowData)user_data;
		auto itemname = data.fullname[6..$];
		bool checked = gtk_check_button_get_active(self) ? true : false;
		// Only cascade to descendants ("all"/"none") when this row is a pure
		// folder, same as graphics_gtk.d's own switch_iter()/toggle_item_checkbox()
		// ("only recurse for non-items") - a row that's itself a real item
		// (e.g. a Hist2 that also has gate/projection items nested under
		// it) toggles only its own shown state, independent of its children.
		if (session.items.byKey.canFind(itemname)) {
			ui.show(itemname, data.main_window.name, checked?"true":"false");
		} else {
			ui.show(itemname, data.main_window.name, checked?"all":"none");
		}
		data.main_window.item_view.recompute_filter_visibility(); // the "shown" filter depends on canvas.itemnames, which may have just changed
	}

	extern(C) static void signal_list_item_factory_bind(GtkSignalListItemFactory* self, GObject* item, gpointer user_data) 
	{
		auto list_item   = cast(GtkListItem*)item;
		auto main_window = cast(MainWindow)user_data;
		Tree* root_node = main_window.item_view.root_node;

		// get checkbutton to connect the "toggled" signal
		// and also the string of the string_list to show the correct label
		auto expander = cast(GtkTreeExpander*)gtk_list_item_get_child(list_item);
		auto box = cast(GtkBox*)gtk_tree_expander_get_child(expander);
		auto checkbutton = cast(GtkCheckButton*)gtk_widget_get_first_child(cast(GtkWidget*)box);
		auto label = cast(GtkLabel*)gtk_widget_get_next_sibling(cast(GtkWidget*)checkbutton);

		 // extract the string get the content (string) of the list model row
		auto tree_list_row = cast(GtkTreeListRow*)gtk_list_item_get_item(list_item);
		auto str_obj  = cast(GtkStringObject*)gtk_tree_list_row_get_item(tree_list_row);
		const char* str = gtk_string_object_get_string(cast(GtkStringObject*)str_obj);

		// format the label string
		char[64] buf;
		import core.stdc.stdio;
		import std.array, std.string, std.conv;
		auto fullname = str.to!string;
		snprintf(buf.ptr,64,"%s", fullname.split('/')[$-1].toStringz);
		//snprintf(buf.ptr,64,"%s -> %d", fullname.split('/')[$-1].toStringz, gtk_list_item_get_position(list_item));
		gtk_label_set_text(label, buf.ptr);
		gtk_tree_expander_set_list_row(cast(GtkTreeExpander*)expander, tree_list_row);
		
		// decide if the expander has to be shown (only if there is at least one
		// child the current filter bar state doesn't hide). find_node() can
		// legitimately return null here for a row GTK is (re)binding for a
		// fullname root_node.remove() has already pruned - same reasoning
		// as refresh_string_list()'s own handling of stale rows.
		auto node = root_node.find_node(fullname);
		gtk_tree_expander_set_hide_expander(cast(GtkTreeExpander*)expander, (node !is null && node.has_visible_children())?false:true);

		import std.algorithm;
		string itemname = fullname[6..$];
		bool do_check;
		if (session.items.byKey.canFind(itemname)) {
			// A row can be BOTH an item and a folder (e.g. a Hist2 that also
			// has gate/projection items nested under it) - same reasoning
			// as sync_with_canvas() below: this row's own shown state is
			// independent of its children's, so reflect only that, never
			// an aggregate over children.
			do_check = main_window.canvas.itemnames.canFind(itemname);
		} else {
			string item_name = itemname~'/';
			// set of all children of fullname in session
			auto n_in_session = session.items.byKey.filter!(n=>n.startsWith(item_name)).count;
			// set of all children of fullname in canvas
			auto n_in_canvas = main_window.canvas.itemnames.filter!(n=>n.startsWith(item_name)).count;
			do_check = (n_in_canvas > 0 && n_in_canvas == n_in_session);
		}
		gtk_check_button_set_active(checkbutton, do_check);
		//if (main_window.canvas.itemnames.canFind(fullname[6..$])) {
		//	gtk_check_button_set_active(checkbutton, true);
		//}

		// make storage for checkbutton data and remember the signal to be able to disconnect it later
		main_window.item_view.treeview_row_data[list_item] = new TreeViewRowData(main_window, fullname, checkbutton);
		main_window.item_view.treeview_row_data[list_item].signal_checked = g_signal_connect(checkbutton, "toggled", &tree_view_checkbutton_toggle, cast(void*)main_window.item_view.treeview_row_data[list_item]);
	}

	extern(C) static void signal_list_item_factory_unbind(GtkSignalListItemFactory* self, GObject* object, gpointer user_data) 
	{
		auto list_item   = cast(GtkListItem*)object;
		auto main_window = cast(MainWindow)user_data;
		// get checkbutton do disconnect the signal
		auto expander      = cast(GtkTreeExpander*)gtk_list_item_get_child    (list_item);
		auto box           = cast(GtkBox*)         gtk_tree_expander_get_child(expander);
		auto checkbutton   = cast(GtkCheckButton*) gtk_widget_get_first_child (cast(GtkWidget*)box);
		// disconnect the signal
		g_signal_handler_disconnect(cast(GObject*)checkbutton, main_window.item_view.treeview_row_data[list_item].signal_checked);
		main_window.item_view.treeview_row_data.remove(list_item);
	}


}


struct MyPlotWidget {

	string window_name;

	GtkBox* main_box;
	
	GtkDrawingArea *drawing_area;
		GtkEventControllerMotion* motion_controller;
		GtkEventControllerScroll* scroll_controller;
		GtkEventControllerKey*    key_controller;
		GtkGestureClick* left_click;
		GtkGestureClick* mid_click;
		GtkGestureClick* right_click;
	
	GtkSeparator* separator;

	GtkScrolledWindow* controls_scrolled_window;

		GtkBox*         controls_box;

			GtkBox*         box_refresh;
				GtkCheckButton* check_fastrefresh;
				GtkCheckButton* check_autorefresh;
			GtkButton*      button_refresh;
			GtkButton*      button_fit;

			GtkSeparator*   sep1;
			
			GtkBox* box_fit_log;
			GtkBox* box_fit; GtkLabel*  label_fit;      GtkCheckButton* check_fit_x, check_fit_y, check_fit_z, check_fit_zoom, check_margin;
			GtkBox* box_log; GtkLabel*  label_log;      GtkCheckButton* check_log_x, check_log_y, check_log_z;

			GtkSeparator*   sep2;

			GtkBox* box_grid_nums;
			GtkBox* box_grid; GtkLabel* label_grid;      GtkCheckButton* check_grid_x, check_grid_y,  check_grid_top,  check_xlabel,   check_fill;
			GtkBox* box_nums; GtkLabel* label_nums;      GtkCheckButton* check_nums_x, check_nums_y,  check_nums_top,  check_ylabel,   check_stat;

			GtkSeparator*   sep3;

			GtkBox* box_colorbar_overlay;
				GtkCheckButton* check_colorbar;
				GtkCheckButton* radio_overlay;

			GtkSpinButton* spin_n_columns;

			GtkBox* box_rowmajor_colmajor;
				GtkCheckButton* radio_rowmajor;
				GtkCheckButton* radio_colmajor;

			GtkSeparator*   sep4;

			GtkDrawingArea* mouse_pos;


	CanvasProperties* canvas; 
	CairoBackend cairo_backend;

	void sync_with_canvas(CanvasProperties *canvas) {
		gtk_check_button_set_active(check_autorefresh, canvas.autorefresh);
		gtk_check_button_set_active(check_fastrefresh, canvas.fastrefresh);
		gtk_check_button_set_active(check_fit_x,       canvas.autoscale[0]);
		gtk_check_button_set_active(check_fit_y,       canvas.autoscale[1]);
		gtk_check_button_set_active(check_fit_z,       canvas.autoscale[2]);
		gtk_check_button_set_active(check_fit_zoom,    canvas.zoom);
		gtk_check_button_set_active(check_margin,      canvas.margin);
		gtk_check_button_set_active(check_log_x,       canvas.transform[0].logscale);
		gtk_check_button_set_active(check_log_y,       canvas.transform[1].logscale);
		gtk_check_button_set_active(check_log_z,       canvas.transform[2].logscale);
		gtk_check_button_set_active(check_grid_x,      canvas.grid[0]);
		gtk_check_button_set_active(check_grid_y,      canvas.grid[1]);
		gtk_check_button_set_active(check_grid_top,    canvas.grid_ontop);
		gtk_check_button_set_active(check_fill,        canvas.filled);
		gtk_check_button_set_active(check_nums_x,      canvas.numbers[0]);
		gtk_check_button_set_active(check_nums_y,      canvas.numbers[1]);
		gtk_check_button_set_active(check_nums_top,    canvas.numbers_ontop);
		gtk_check_button_set_active(check_stat,        canvas.stats);
		gtk_check_button_set_active(check_colorbar,    canvas.color_bar);
		gtk_spin_button_set_value(spin_n_columns, canvas.columns_or_rows);
		if (canvas.display_mode == DisplayMode.overlay) gtk_check_button_set_active(radio_overlay,  true);
		if (canvas.display_mode == DisplayMode.rows)    gtk_check_button_set_active(radio_rowmajor, true);
		if (canvas.display_mode == DisplayMode.columns) gtk_check_button_set_active(radio_colmajor, true);
	}

	extern(C)
	static void mousePosDrawFunc(GtkDrawingArea* drawingArea, cairo_t* cr, int width, int height, void* userData) {
		//import std.stdio;
		//writeln("mousePosDrawFunc");
		CairoBackend backend = (cast(CairoBackend)userData);
		GtkAllocation size;
		gtk_widget_get_allocation(cast(GtkWidget*)backend.drawing_area, &size);
		cairo_set_source_rgba(cr, 0,0,0,1);

		cairo_set_font_size(cr, 14);
		static char[256] buffer;
		import core.stdc.stdio;

		// While a selection box is being dragged, graphics.d's own
		// show_value_selection_box() already feeds show_mouse_pos()
		// the box's dx/dy extent instead of the absolute cursor
		// position (same as graphics_gtk.d's own setMousePosLabel) -
		// only the label here needs to follow suit.
		bool selection_box = backend.painter.draw_selection_box;
		const(char)* x_label = selection_box ? "dx = %.9g".ptr : "x = %.9g".ptr;
		const(char)* y_label = selection_box ? "dy = %.9g".ptr : "y = %.9g".ptr;

		snprintf(buffer.ptr, buffer.length, x_label, backend.mouse_pos[0]);
		cairo_move_to(cr, 20,20);
		cairo_show_text(cr, buffer.ptr);
		cairo_stroke(cr);

		snprintf(buffer.ptr, buffer.length, y_label, backend.mouse_pos[1]);
		cairo_move_to(cr, 180,20);
		cairo_show_text(cr, buffer.ptr);
		cairo_stroke(cr);

		if (!selection_box) {
			snprintf(buffer.ptr, buffer.length, "z = %.9g", backend.mouse_pos[2]);
			cairo_move_to(cr, 340,20);
			cairo_show_text(cr, buffer.ptr);
			cairo_stroke(cr);			
		}

		if (backend.mouse_value !is double.init) {
			snprintf(buffer.ptr, buffer.length, "value = %.9g", backend.mouse_value);
			cairo_move_to(cr, 20,40);
			cairo_show_text(cr, buffer.ptr);
			cairo_stroke(cr);			
		}

		if (backend.mouse_itemname !is null) {
			import std.string;
			snprintf(buffer.ptr, buffer.length, "%s", backend.mouse_itemname.toStringz);
			cairo_move_to(cr, 180,40);
			cairo_show_text(cr, buffer.ptr);
			cairo_stroke(cr);			
		}
	}

	extern(C) 
	static void drawFunc(GtkDrawingArea* drawingArea, cairo_t* cr, int width, int height, void* userData) {
		CairoBackend backend = (cast(CairoBackend)userData);
		GtkAllocation size;
		gtk_widget_get_allocation(cast(GtkWidget*)backend.drawing_area, &size);
		//gtk_widget_get_allocation(cast(GtkWidget*)drawingArea, &size);

		backend.set_cr(cr, size.width, size.height);
		backend.canvas.width = size.width;
		backend.canvas.height = size.height;
		backend.painter.draw_content();
	}
	extern(C) 
	static void destroyNotify(void *data) {
	}

	// mouse motion
	extern(C)
	static void drawing_area_motion_callback(GtkEventControllerMotion* self,
	                                         gdouble x, gdouble y, gpointer user_data) {
		bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
		bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
		CairoBackend cairo_backend = cast(CairoBackend)user_data;
		//import std.stdio;
		//writeln("motion ", ctrl, " ", gtk_event_controller_get_current_event_state(cast(GtkEventController*)self));
		cairo_backend.painter.mouse_motion(x,y,cairo_backend,ctrl,shift);
	}
	// mouse enter
	extern(C) static void drawing_area_enter_callback(GtkEventControllerMotion* self,
	                                         gdouble x, gdouble y, gpointer user_data) {
		CairoBackend cairo_backend = cast(CairoBackend)user_data;
		//import std.stdio;
		//writeln("enter");
		gtk_widget_grab_focus(cast(GtkWidget*)cairo_backend.drawing_area);
	}
	// mouse leaving
	extern(C) static void drawing_area_leave_callback(GtkEventControllerMotion* self,
	                                         gdouble x, gdouble y, gpointer user_data) {
		CairoBackend cairo_backend = cast(CairoBackend)user_data;
		//import std.stdio;
		//writeln("leave");
		//cairo_backend.painter.mouse_leaving(cairo_backend);
	}

	// mouse wheel
	extern(C)
	static void drawing_area_scroll_callback(GtkEventControllerScroll* self,
	                                         gdouble dx, gdouble dy, gpointer user_data) {
		bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
		bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
		CairoBackend cairo_backend = cast(CairoBackend)user_data;
		cairo_backend.painter.scroll(dx,dy,ctrl,shift);
	}


	// keyboard shortcut
	extern(C)
	static void drawing_area_key_pressed_callback(GtkEventControllerKey* self,
	                                              guint keyval, guint keycode, GdkModifierType state, gpointer user_data) {
		import ui;
		string name = *(cast(string*)user_data);
		switch(keyval) {
			case '1': .. case '9': gtk_spin_button_set_value(Gtk4NativeGui.main_windows[name].plot_widget.spin_n_columns, keyval-'0'); break;
			case 'u': ui.winrefresh(name);                                                                                             break;
			case 'p': ui.winfastpoll(name);                                                                                                break;
			case 'q': ui.winzoom(name,1*1.2);                                                                                          break;
			case 'e': ui.winzoom(name,1/1.1666666666);                                                                                 break;
			case 'a': ui.winmove(name,'x',-0.2);                                                                                       break;
			case 'd': ui.winmove(name,'x',+0.2);                                                                                       break;
			case 's': ui.winmove(name,'y',-0.2);                                                                                       break;
			case 'w': ui.winmove(name,'y',+0.2);                                                                                       break;
			case 'o': ui.overlay(name);                                                                                                break;
			case 'b': ui.colorbar(name);                                                                                               break;
			case 'c': gtk_check_button_set_active(Gtk4NativeGui.main_windows[name].plot_widget.radio_colmajor, true);                  break;
			case 'r': gtk_check_button_set_active(Gtk4NativeGui.main_windows[name].plot_widget.radio_rowmajor, true);                  break;
			case 'z': ui.autoscale(name, 'z', "toggle");                                                                               break;
			case 'x': ui.autoscale(name, 'x', "toggle");                                                                               break;
			case 'y': ui.autoscale(name, 'y', "toggle");                                                                               break;
			case 'l': ui.logscale (name, Gtk4NativeGui.main_windows[name].plot_widget.canvas.dim==2?'z':'y', "toggle");                break;
			case 'f': ui.winfit(name);                                                                                                 break;
			case 'm': ui.winautozoom(name, "toggle");                      break;
			case 't': ui.winshowstats(name, "toggle");                     break;
			case 'i': ui.windrawfilled(name, "toggle");                    break;
			default: {}
		}
	}


	this(string name, CanvasProperties *canvas_properties) {
		import ui;
		import std.stdio;
		//writeln("MyPlotWidget constructor");
		window_name  = name.dup;
		drawing_area = cast(GtkDrawingArea*)gtk_drawing_area_new();
		gtk_widget_set_can_focus(cast(GtkWidget*)drawing_area, true);
		gtk_widget_set_focusable(cast(GtkWidget*)drawing_area, true);
		mouse_pos    = cast(GtkDrawingArea*)gtk_drawing_area_new();

		canvas        = canvas_properties;
		cairo_backend = new CairoBackend(drawing_area, canvas, mouse_pos);

		main_box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		controls_box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		controls_scrolled_window = cast(GtkScrolledWindow*)gtk_scrolled_window_new();
		gtk_scrolled_window_set_propagate_natural_width(controls_scrolled_window, true);
		gtk_scrolled_window_set_propagate_natural_height(controls_scrolled_window, true);
		gtk_scrolled_window_set_child(controls_scrolled_window, cast(GtkWidget*)controls_box);

		// "slow" (winpoll) and "auto"/fast (winfastpoll) are two distinct
		// periodic-refresh rates, same as graphics_gtk.d's own
		// check_autorefresh("slow")/check_fastrefresh("auto") pair -
		// this file used to have only the "slow"/winpoll one, mislabeled
		// "auto\nrefr.".
		check_autorefresh = cast(GtkCheckButton*)gtk_check_button_new_with_label("slow");
		extern(C) static void check_autorefresh_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.winpoll(*(cast(string*)user_data), gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		g_signal_connect(check_autorefresh, "toggled", &check_autorefresh_toggled, cast(void*)&window_name);
		gtk_check_button_set_active(check_autorefresh, canvas.autorefresh);

		check_fastrefresh = cast(GtkCheckButton*)gtk_check_button_new_with_label("auto");
		extern(C) static void check_fastrefresh_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.winfastpoll(*(cast(string*)user_data), gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		g_signal_connect(check_fastrefresh, "toggled", &check_fastrefresh_toggled, cast(void*)&window_name);
		gtk_check_button_set_active(check_fastrefresh, canvas.fastrefresh);

		box_refresh = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		gtk_box_append(box_refresh, cast(GtkWidget*)check_fastrefresh);
		gtk_box_append(box_refresh, cast(GtkWidget*)check_autorefresh);

		// Symbolic icons, same as graphics_gtk.d's own
		// button_refresh/button_fit (its version(gtk4) branch uses
		// setIconName with these same two icon names).
		button_refresh = cast(GtkButton*)gtk_button_new();
		gtk_button_set_icon_name(button_refresh, "view-refresh-symbolic");
		gtk_widget_set_tooltip_text(cast(GtkWidget*)button_refresh, "redraw window ('u')");
		// reduce padding top and bottom from button
			//GtkCssProvider* provider = gtk_css_provider_new();
			//gtk_css_provider_load_from_data(provider, "#custom_button { border: none; margin: 0px; padding-top: 0px; padding-bottom: 0px; min-height: 10px; height: 10px; }", -1);
			//GdkDisplay* display = gdk_display_get_default();
			//gtk_style_context_add_provider_for_display(display, cast(GtkStyleProvider*)provider, 800/+GTK_STYLE_PROVIDER_PRIORITY_USER+/);
			//// Set the button's CSS name to the custom style (ID selector)
			//gtk_widget_set_name(cast(GtkWidget*)button_refresh, "custom_button");

		gtk_widget_set_size_request(cast(GtkWidget*)button_refresh,20,20);
		extern(C) static void button_refresh_clicked(GtkButton* self,  gpointer user_data) {
			ui.winrefresh(*(cast(string*)user_data));
		}
		g_signal_connect(button_refresh, "clicked", &button_refresh_clicked, cast(void*)&window_name);

		// "fit all visible items to canvas" - graphics_gtk.d's own
		// button_fit (previously only reachable here via the 'f'
		// keyboard shortcut, with no button of its own).
		button_fit = cast(GtkButton*)gtk_button_new();
		gtk_button_set_icon_name(button_fit, "zoom-fit-best-symbolic");
		gtk_widget_set_tooltip_text(cast(GtkWidget*)button_fit, "fit all visible items to canvas ('f')");
		gtk_widget_set_size_request(cast(GtkWidget*)button_fit,20,20);
		extern(C) static void button_fit_clicked(GtkButton* self,  gpointer user_data) {
			ui.winfit(*(cast(string*)user_data));
		}
		g_signal_connect(button_fit, "clicked", &button_fit_clicked, cast(void*)&window_name);

		gtk_box_append(controls_box, cast(GtkWidget*)box_refresh);
		gtk_box_append(controls_box, cast(GtkWidget*)button_refresh);
		gtk_box_append(controls_box, cast(GtkWidget*)button_fit);

		sep1 = cast(GtkSeparator*)gtk_separator_new(GTK_ORIENTATION_VERTICAL);
		gtk_box_append(controls_box, cast(GtkWidget*)sep1);

		// fit (autoscale) for all 3 axis
		label_fit = cast(GtkLabel*)gtk_label_new("fit:");
		check_fit_x = cast(GtkCheckButton*)gtk_check_button_new_with_label("X");
		check_fit_y = cast(GtkCheckButton*)gtk_check_button_new_with_label("Y");
		check_fit_z = cast(GtkCheckButton*)gtk_check_button_new_with_label("Z");
		check_fit_zoom = cast(GtkCheckButton*)gtk_check_button_new_with_label("zm");
		// "a margin will be added to the boundaries of items" (ui.winmargin's
		// own doc comment) - graphics_gtk.d's own check_margin("mg"),
		// previously missing here entirely.
		check_margin = cast(GtkCheckButton*)gtk_check_button_new_with_label("mg");
		gtk_check_button_set_active(check_fit_x, canvas.autoscale[0]);
		gtk_check_button_set_active(check_fit_y, canvas.autoscale[1]);
		gtk_check_button_set_active(check_fit_z, canvas.autoscale[2]);
		gtk_check_button_set_active(check_fit_zoom, canvas.zoom);
		gtk_check_button_set_active(check_margin, canvas.margin);
		extern(C) static void check_fit_x_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.autoscale(*(cast(string*)user_data), 'x', gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_fit_y_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.autoscale(*(cast(string*)user_data), 'y', gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_fit_z_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.autoscale(*(cast(string*)user_data), 'z', gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_fit_zoom_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.winautozoom(*(cast(string*)user_data), gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_margin_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.winmargin(*(cast(string*)user_data), gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		g_signal_connect(check_fit_x, "toggled", &check_fit_x_toggled, cast(void*)&window_name);
		g_signal_connect(check_fit_y, "toggled", &check_fit_y_toggled, cast(void*)&window_name);
		g_signal_connect(check_fit_z, "toggled", &check_fit_z_toggled, cast(void*)&window_name);
		g_signal_connect(check_fit_zoom, "toggled", &check_fit_zoom_toggled, cast(void*)&window_name);
		g_signal_connect(check_margin, "toggled", &check_margin_toggled, cast(void*)&window_name);

		// logscale for all 3 axis
		label_log = cast(GtkLabel*)gtk_label_new("log:");
		check_log_x = cast(GtkCheckButton*)gtk_check_button_new_with_label("X");
		check_log_y = cast(GtkCheckButton*)gtk_check_button_new_with_label("Y");
		check_log_z = cast(GtkCheckButton*)gtk_check_button_new_with_label("Z");
		gtk_check_button_set_active(check_log_x, canvas.transform[0].logscale);
		gtk_check_button_set_active(check_log_y, canvas.transform[1].logscale);
		gtk_check_button_set_active(check_log_z, canvas.transform[2].logscale);
		extern(C) static void check_log_x_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.logscale(*(cast(string*)user_data), 'x', gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_log_y_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.logscale(*(cast(string*)user_data), 'y', gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_log_z_toggled(GtkToggleButton* self,  gpointer user_data) {
			ui.logscale(*(cast(string*)user_data), 'z', gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		g_signal_connect(check_log_x, "toggled", &check_log_x_toggled, cast(void*)&window_name);
		g_signal_connect(check_log_y, "toggled", &check_log_y_toggled, cast(void*)&window_name);
		g_signal_connect(check_log_z, "toggled", &check_log_z_toggled, cast(void*)&window_name);

		box_fit = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		box_log = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		box_fit_log = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		gtk_box_append(box_fit_log, cast(GtkWidget*)box_fit);
		gtk_box_append(box_fit_log, cast(GtkWidget*)box_log);

		gtk_widget_set_size_request(cast(GtkWidget*)label_fit, 30,0);
		gtk_box_append(box_fit, cast(GtkWidget*)label_fit);
		gtk_box_append(box_fit, cast(GtkWidget*)check_fit_x);
		gtk_box_append(box_fit, cast(GtkWidget*)check_fit_y);
		gtk_box_append(box_fit, cast(GtkWidget*)check_fit_z);
		gtk_box_append(box_fit, cast(GtkWidget*)check_fit_zoom);

		gtk_widget_set_size_request(cast(GtkWidget*)label_log, 30,0);
		gtk_box_append(box_log, cast(GtkWidget*)label_log);
		gtk_box_append(box_log, cast(GtkWidget*)check_log_x);
		gtk_box_append(box_log, cast(GtkWidget*)check_log_y);
		gtk_box_append(box_log, cast(GtkWidget*)check_log_z);
		gtk_box_append(box_log, cast(GtkWidget*)check_margin);

		gtk_box_append(controls_box, cast(GtkWidget*)box_fit_log);

		sep2 = cast(GtkSeparator*)gtk_separator_new(GTK_ORIENTATION_VERTICAL);
		gtk_box_append(controls_box, cast(GtkWidget*)sep2);



		// grid for all 3 axis
		label_grid = cast(GtkLabel*)gtk_label_new("grid:");
		check_grid_x = cast(GtkCheckButton*)gtk_check_button_new_with_label("X");
		check_grid_y = cast(GtkCheckButton*)gtk_check_button_new_with_label("Y");
		check_grid_top = cast(GtkCheckButton*)gtk_check_button_new_with_label("top");
		check_xlabel = cast(GtkCheckButton*)gtk_check_button_new_with_label("xlab");
		check_ylabel = cast(GtkCheckButton*)gtk_check_button_new_with_label("ylab");
		check_fill = cast(GtkCheckButton*)gtk_check_button_new_with_label("fill");
		check_stat = cast(GtkCheckButton*)gtk_check_button_new_with_label("st");
		gtk_check_button_set_active(check_grid_x, canvas.grid[0]);
		gtk_check_button_set_active(check_grid_y, canvas.grid[1]);
		gtk_check_button_set_active(check_grid_top, canvas.grid_ontop);
		gtk_check_button_set_active(check_xlabel, canvas.axislabel[0]);
		gtk_check_button_set_active(check_ylabel, canvas.axislabel[1]);
		gtk_check_button_set_active(check_fill, canvas.filled);
		gtk_check_button_set_active(check_stat, canvas.stats);
		extern(C) static void check_grid_x_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.grid(*(cast(string*)user_data), "x", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_grid_y_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.grid(*(cast(string*)user_data), "y", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_grid_top_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.grid(*(cast(string*)user_data), "top", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_xlabel_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.label(*(cast(string*)user_data), "x", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_ylabel_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.label(*(cast(string*)user_data), "y", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_fill_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.windrawfilled(*(cast(string*)user_data), gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_stat_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.winshowstats(*(cast(string*)user_data), gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		g_signal_connect(check_grid_x,   "toggled", &check_grid_x_toggled,   cast(void*)&window_name);
		g_signal_connect(check_grid_y,   "toggled", &check_grid_y_toggled,   cast(void*)&window_name);
		g_signal_connect(check_grid_top, "toggled", &check_grid_top_toggled, cast(void*)&window_name);
		g_signal_connect(check_xlabel,   "toggled", &check_xlabel_toggled,   cast(void*)&window_name);
		g_signal_connect(check_ylabel,   "toggled", &check_ylabel_toggled,   cast(void*)&window_name);
		g_signal_connect(check_fill,     "toggled", &check_fill_toggled,     cast(void*)&window_name);
		g_signal_connect(check_stat,     "toggled", &check_stat_toggled,     cast(void*)&window_name);

		// numbers for all 3 axis
		label_nums = cast(GtkLabel*)gtk_label_new("nums:");
		check_nums_x = cast(GtkCheckButton*)gtk_check_button_new_with_label("X");
		check_nums_y = cast(GtkCheckButton*)gtk_check_button_new_with_label("Y");
		check_nums_top = cast(GtkCheckButton*)gtk_check_button_new_with_label("top");
		gtk_check_button_set_active(check_nums_x, canvas.numbers[0]);
		gtk_check_button_set_active(check_nums_y, canvas.numbers[1]);
		gtk_check_button_set_active(check_nums_top, canvas.numbers_ontop);
		extern(C) static void check_nums_x_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.numbers(*(cast(string*)user_data), "x", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_nums_y_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.numbers(*(cast(string*)user_data), "y", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		extern(C) static void check_nums_top_toggled(GtkToggleButton* self, gpointer user_data) {
			ui.numbers(*(cast(string*)user_data), "top", gtk_check_button_get_active(cast(GtkCheckButton*)self)?"true":"false");
		}
		g_signal_connect(check_nums_x, "toggled", &check_nums_x_toggled, cast(void*)&window_name);
		g_signal_connect(check_nums_y, "toggled", &check_nums_y_toggled, cast(void*)&window_name);
		g_signal_connect(check_nums_top, "toggled", &check_nums_top_toggled, cast(void*)&window_name);

		box_grid = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		box_nums = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		box_grid_nums = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		gtk_box_append(box_grid_nums, cast(GtkWidget*)box_grid);
		gtk_box_append(box_grid_nums, cast(GtkWidget*)box_nums);

		gtk_widget_set_size_request(cast(GtkWidget*)label_grid, 50,0);
		gtk_box_append(box_grid, cast(GtkWidget*)label_grid);
		gtk_box_append(box_grid, cast(GtkWidget*)check_grid_x);
		gtk_box_append(box_grid, cast(GtkWidget*)check_grid_y);
		gtk_box_append(box_grid, cast(GtkWidget*)check_grid_top);
		gtk_box_append(box_grid, cast(GtkWidget*)check_xlabel);
		gtk_box_append(box_grid, cast(GtkWidget*)check_fill);

		gtk_widget_set_size_request(cast(GtkWidget*)label_nums, 50,0);
		gtk_box_append(box_nums, cast(GtkWidget*)label_nums);
		gtk_box_append(box_nums, cast(GtkWidget*)check_nums_x);
		gtk_box_append(box_nums, cast(GtkWidget*)check_nums_y);
		gtk_box_append(box_nums, cast(GtkWidget*)check_nums_top);
		gtk_box_append(box_nums, cast(GtkWidget*)check_ylabel);
		gtk_box_append(box_nums, cast(GtkWidget*)check_stat);

		gtk_box_append(controls_box, cast(GtkWidget*)box_grid_nums);


		sep3 = cast(GtkSeparator*)gtk_separator_new(GTK_ORIENTATION_VERTICAL);
		gtk_box_append(controls_box, cast(GtkWidget*)sep3);


		check_colorbar = cast(GtkCheckButton*)gtk_check_button_new_with_label("colorbar");
		gtk_check_button_set_active(check_colorbar, canvas.color_bar);
		radio_overlay = cast(GtkCheckButton*)gtk_check_button_new_with_label("overlay");
		radio_rowmajor = cast(GtkCheckButton*)gtk_check_button_new_with_label("rows");
		radio_colmajor = cast(GtkCheckButton*)gtk_check_button_new_with_label("columns");
		gtk_check_button_set_group(radio_rowmajor, radio_overlay);
		gtk_check_button_set_group(radio_colmajor, radio_overlay);

		if (canvas.display_mode == DisplayMode.overlay) gtk_check_button_set_active(radio_overlay, true);
		if (canvas.display_mode == DisplayMode.rows)    gtk_check_button_set_active(radio_rowmajor, true);
		if (canvas.display_mode == DisplayMode.columns) gtk_check_button_set_active(radio_colmajor, true);


		box_colorbar_overlay = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
		gtk_box_append(box_colorbar_overlay, cast(GtkWidget*)check_colorbar);
		gtk_box_append(box_colorbar_overlay, cast(GtkWidget*)radio_overlay);

		spin_n_columns = cast(GtkSpinButton*)gtk_spin_button_new_with_range(1,50,1);
		
		box_rowmajor_colmajor = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
		gtk_box_append(box_rowmajor_colmajor, cast(GtkWidget*)radio_rowmajor);
		gtk_box_append(box_rowmajor_colmajor, cast(GtkWidget*)radio_colmajor);

		extern(C) static void check_colorbar_toggled(GtkCheckButton* self, gpointer user_data) {
			string name = *(cast(string*)user_data);
			ui.colorbar(name, gtk_check_button_get_active(self)?"true":"false");
		}
		g_signal_connect(check_colorbar, "toggled", &check_colorbar_toggled, cast(void*)&window_name);

		extern(C) static void radio_overlay_toggled(GtkCheckButton* self, gpointer user_data) {
			string name = *(cast(string*)user_data);
			if (gtk_check_button_get_active(self)) ui.overlay(name);
		}
		g_signal_connect(radio_overlay, "toggled", &radio_overlay_toggled, cast(void*)&window_name);

		extern(C) static void radio_rowmajor_toggled(GtkCheckButton* self, gpointer user_data) {
			string name = *(cast(string*)user_data);
			if (gtk_check_button_get_active(self)) ui.rows(name, cast(int)gtk_spin_button_get_value(Gtk4NativeGui.main_windows[name].plot_widget.spin_n_columns));
		}
		g_signal_connect(radio_rowmajor, "toggled", &radio_rowmajor_toggled, cast(void*)&window_name);

		extern(C) static void radio_colmajor_toggled(GtkCheckButton* self, gpointer user_data) {
			string name = *(cast(string*)user_data);
			if (gtk_check_button_get_active(self)) ui.columns(name, cast(int)gtk_spin_button_get_value(Gtk4NativeGui.main_windows[name].plot_widget.spin_n_columns));
		}
		g_signal_connect(radio_colmajor, "toggled", &radio_colmajor_toggled, cast(void*)&window_name);




		gtk_spin_button_set_value(spin_n_columns, canvas.columns_or_rows);

		gtk_box_append(controls_box, cast(GtkWidget*)box_colorbar_overlay);
		gtk_box_append(controls_box, cast(GtkWidget*)spin_n_columns);
		gtk_box_append(controls_box, cast(GtkWidget*)box_rowmajor_colmajor);


		extern(C) static void spin_n_columns_changed(GtkSpinButton* self, gpointer user_data) {
			string name = *(cast(string*)user_data);
			if (Gtk4NativeGui.main_windows[name].plot_widget.canvas.display_mode == DisplayMode.rows)    ui.rows   (name, cast(int)gtk_spin_button_get_value(self));
			if (Gtk4NativeGui.main_windows[name].plot_widget.canvas.display_mode == DisplayMode.columns) ui.columns(name, cast(int)gtk_spin_button_get_value(self));
		}
		g_signal_connect(spin_n_columns, "value-changed", &spin_n_columns_changed, cast(void*)&window_name);

		sep4 = cast(GtkSeparator*)gtk_separator_new(GTK_ORIENTATION_VERTICAL);
		gtk_box_append(controls_box, cast(GtkWidget*)sep4);


		gtk_widget_set_size_request(cast(GtkWidget*)mouse_pos, 600, 20);
		gtk_drawing_area_set_draw_func(mouse_pos, &mousePosDrawFunc, cast(void*)cairo_backend, null);
		gtk_box_append(controls_box, cast(GtkWidget*)mouse_pos);
		import std.string;
		gtk_widget_set_hexpand(cast(GtkWidget*)drawing_area, true);
		gtk_widget_set_vexpand(cast(GtkWidget*)drawing_area, true);
		gtk_box_append(main_box, cast(GtkWidget*)drawing_area);
		gtk_widget_set_size_request(cast(GtkWidget*)drawing_area, 100, 50);
		gtk_drawing_area_set_draw_func(drawing_area, &drawFunc, cast(void*)cairo_backend, &destroyNotify);
		separator = cast(GtkSeparator*)gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
		gtk_box_append(main_box, cast(GtkWidget*)separator);
		gtk_box_append(main_box, cast(GtkWidget*)controls_scrolled_window);


		// attach motion controller to drawing_area widget
		motion_controller = cast(GtkEventControllerMotion*) gtk_event_controller_motion_new();
		g_signal_connect(motion_controller, "motion", &drawing_area_motion_callback, cast(void*)cairo_backend);
		g_signal_connect(motion_controller, "enter", &drawing_area_enter_callback, cast(void*)cairo_backend);
		g_signal_connect(motion_controller, "leave", &drawing_area_leave_callback, cast(void*)cairo_backend);
		gtk_widget_add_controller(cast(GtkWidget*)drawing_area, cast(GtkEventController*)motion_controller);

		// attach scroll controller to drawing_area widget
		scroll_controller = cast(GtkEventControllerScroll*) gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_VERTICAL | GTK_EVENT_CONTROLLER_SCROLL_HORIZONTAL);
		g_signal_connect(scroll_controller, "scroll", &drawing_area_scroll_callback, cast(void*)cairo_backend);
		gtk_widget_add_controller(cast(GtkWidget*)drawing_area, cast(GtkEventController*)scroll_controller);

		key_controller = cast(GtkEventControllerKey*)gtk_event_controller_key_new();
		g_signal_connect(key_controller, "key-pressed", &drawing_area_key_pressed_callback, cast(void*)&window_name);
		gtk_widget_add_controller(cast(GtkWidget*)drawing_area, cast(GtkEventController*)key_controller);



		// left mouse button
		extern(C) static void drawing_area_left_click_callback(GtkGestureClick* self, int nPress,
		                                              gdouble x, gdouble y, gpointer user_data) {
			bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
			bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
			CairoBackend cairo_backend = cast(CairoBackend)user_data;
			cairo_backend.painter.left_button_pressed(nPress,x,y,cairo_backend,ctrl,shift);
		}
		extern(C) static void drawing_area_left_release_callback(GtkGestureClick* self, int nPress,
		                                              gdouble x, gdouble y, gpointer user_data) {
			bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
			bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
			CairoBackend cairo_backend = cast(CairoBackend)user_data;
			cairo_backend.painter.left_button_released(nPress,x,y,ctrl,shift);
		}
		left_click = cast(GtkGestureClick*)gtk_gesture_click_new();
		gtk_gesture_single_set_button(cast(GtkGestureSingle*)left_click, GdkButton.PRIMARY);
		g_signal_connect(left_click, "pressed", &drawing_area_left_click_callback, cast(void*)cairo_backend);
		g_signal_connect(left_click, "released", &drawing_area_left_release_callback, cast(void*)cairo_backend);
		gtk_widget_add_controller(cast(GtkWidget*)drawing_area, cast(GtkEventController*)left_click);

		// middle mouse button
		extern(C) static void drawing_area_mid_click_callback(GtkGestureClick* self, int nPress,
		                                              gdouble x, gdouble y, gpointer user_data) {
			bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
			bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
			CairoBackend cairo_backend = cast(CairoBackend)user_data;
			cairo_backend.painter.mid_button_pressed(nPress,x,y,cairo_backend,ctrl,shift);
		}
		extern(C) static void drawing_area_mid_release_callback(GtkGestureClick* self, int nPress,
		                                              gdouble x, gdouble y, gpointer user_data) {
			bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
			bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
			CairoBackend cairo_backend = cast(CairoBackend)user_data;
			cairo_backend.painter.mid_button_released(nPress,x,y,ctrl,shift);
		}
		mid_click = cast(GtkGestureClick*)gtk_gesture_click_new();
		gtk_gesture_single_set_button(cast(GtkGestureSingle*)mid_click, GdkButton.MIDDLE);
		g_signal_connect(mid_click, "pressed", &drawing_area_mid_click_callback, cast(void*)cairo_backend);
		g_signal_connect(mid_click, "released", &drawing_area_mid_release_callback, cast(void*)cairo_backend);
		gtk_widget_add_controller(cast(GtkWidget*)drawing_area, cast(GtkEventController*)mid_click);

		// right mouse button
		extern(C) static void drawing_area_right_click_callback(GtkGestureClick* self, int nPress,
		                                              gdouble x, gdouble y, gpointer user_data) {
			bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
			bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
			CairoBackend cairo_backend = cast(CairoBackend)user_data;
			GtkAllocation size;
			gtk_widget_get_allocation(cast(GtkWidget*)cairo_backend.drawing_area, &size);
			cairo_backend.painter.canvas.width  = size.width;
			cairo_backend.painter.canvas.height = size.height;
			cairo_backend.painter.right_button_pressed(nPress,x,y,ctrl,shift);
		}
		extern(C) static void drawing_area_right_release_callback(GtkGestureClick* self, int nPress,
		                                              gdouble x, gdouble y, gpointer user_data) {
			bool ctrl  = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_CONTROL_MASK) != 0;
			bool shift = (gtk_event_controller_get_current_event_state(cast(GtkEventController*)self) & GDK_SHIFT_MASK  ) != 0;
			CairoBackend cairo_backend = cast(CairoBackend)user_data;
			cairo_backend.painter.right_button_released(nPress,x,y,ctrl,shift);
		}
		right_click = cast(GtkGestureClick*)gtk_gesture_click_new();
		gtk_gesture_single_set_button(cast(GtkGestureSingle*)right_click, GdkButton.SECONDARY);
		g_signal_connect(right_click, "pressed", &drawing_area_right_click_callback, cast(void*)cairo_backend);
		g_signal_connect(right_click, "released", &drawing_area_right_release_callback, cast(void*)cairo_backend);
		gtk_widget_add_controller(cast(GtkWidget*)drawing_area, cast(GtkEventController*)right_click);

	}
}








class CairoBackend : BackendInterface
{
	GtkDrawingArea *drawing_area;
	CanvasProperties *canvas;
	GtkDrawingArea *mouse_pos_drawing_area;
	CanvasPainter painter;
	this (GtkDrawingArea *area, CanvasProperties *canvas_properties, GtkDrawingArea* mpda) {
		drawing_area = area;
		canvas       = canvas_properties;
		mouse_pos_drawing_area = mpda;
		painter      = CanvasPainter(canvas, this);
	}

	double[3] mouse_pos;
	double    mouse_value;
	string    mouse_itemname;

	cairo_t* cr;
	int width, height;
	void set_cr(cairo_t* c, int w, int h) {
		cr = c;
		width = w;
		height = h;
	}

	override bool inverted_y_direction() {
		return true;
	}
	override bool text_with_border() {
		return true;
	}

	override void initialize() {
	}

	override void finish() {
	}

	override void reset_clip() {
		cairo_reset_clip(cr);
		cairo_rectangle(cr, 0,0, width, height);		
		cairo_clip(cr);
	}
	override void set_clip(double x1, double y1, double x2, double y2) {
		cairo_reset_clip(cr);
		cairo_rectangle(cr, x1,y1, x2-x1, y2-y1);		
		cairo_clip(cr);
	}
	override void clear(double r, double g, double b) {
		cairo_save(cr);
		cairo_set_source_rgba(cr, r,g,b,1);
		cairo_paint(cr);
		cairo_restore(cr);		
	}
	override void set_color(double r, double g, double b, double a = 1) {
		cairo_set_source_rgba(cr, r,g,b,a);
	}
	double line_width;
	override void set_line_width(double w) {
		line_width = w;
		cairo_set_line_width(cr, w);
	}
	override double get_line_width() {
		return line_width;
	}
	override void vertical_line(double x, double y1, double y2) {
		cairo_move_to(cr, x, y1);
		cairo_line_to(cr, x, y2);
	}
	override void horizontal_line(double y, double x1, double x2) {
		cairo_move_to(cr, x1, y);
		cairo_line_to(cr, x2, y);
	}
	override void line(double x1, double y1, double x2, double y2) {
		cairo_move_to(cr, x1, y1);
		cairo_line_to(cr, x2, y2);
	}
	override void rectangle(double x1, double y1, double x2, double y2)
	{
		cairo_rectangle(cr, x1,y1, x2-x1, y2-y1);
	}
	override void polygon(double[2][] xys) {
		foreach(i,xy;xys) {
			if (!i) cairo_move_to(cr, xy[0], xy[1]);
			else    cairo_line_to(cr, xy[0], xy[1]);
		}
		cairo_line_to(cr, xys[0][0], xys[0][1]);
	}
	override void fill() {
		cairo_fill(cr);
	}
	override void stroke() {
		cairo_stroke(cr);
	}
	struct Bitmap {
		uint[] data;
		cairo_surface_t* surface;
		cairo_pattern_t* pattern;
		int w,h;
		int stride;
	}
	Bitmap[ulong] bitmaps;
	ulong bitmap_counter = 0;
	@trusted
	override ulong    create_bitmap(int w, int h) {
		ulong handle = ++bitmap_counter;

		Bitmap bmp;
		auto stride = cairo_format_stride_for_width(CAIRO_FORMAT_ARGB32, w);
		bmp.data = new uint[](w*h);
		bmp.w = w;
		bmp.h = h;
		bmp.stride = stride;		

		bmp.surface = cairo_image_surface_create_for_data(cast(ubyte*)bmp.data.ptr, CAIRO_FORMAT_ARGB32, w, h, stride);
		bmp.pattern = cairo_pattern_create_for_surface(bmp.surface);
		cairo_pattern_set_filter(bmp.pattern, CAIRO_FILTER_NEAREST);

		bitmaps[handle] = bmp;
		return handle;
	}
	override void   destroy_bitmap(ulong handle) {
		bitmaps[handle].data = null;
		cairo_pattern_destroy(bitmaps[handle].pattern);
		cairo_surface_destroy(bitmaps[handle].surface);
		bitmaps.remove(handle);
	}
	@trusted
	override uint[] access_bitmap_data(ulong handle) {
		return bitmaps[handle].data;
	}
	override void    access_bitmap_done(ulong handle) {
		bitmaps[handle].surface.destroy;
		bitmaps[handle].pattern.destroy;
		bitmaps[handle].surface = cairo_image_surface_create_for_data (cast(ubyte*)bitmaps[handle].data.ptr, CAIRO_FORMAT_ARGB32, bitmaps[handle].w, bitmaps[handle].h, bitmaps[handle].stride);
		bitmaps[handle].pattern = cairo_pattern_create_for_surface(bitmaps[handle].surface);
		cairo_pattern_set_filter(bitmaps[handle].pattern, CAIRO_FILTER_NEAREST);
	}
	override void draw_bitmap(ulong handle, double sx, double sy, double sw, double sh,
		                                  double dx, double dy, double dw, double dh) {
		cairo_save(cr);
			cairo_translate(cr, dx,dy);
			cairo_scale(cr, dw/sw, dh/sh);
			cairo_translate(cr,-sx,-sy);
			cairo_rectangle(cr, sx,sy, sw,sh);
			cairo_set_source(cr, bitmaps[handle].pattern);
			cairo_fill(cr);
		cairo_restore(cr);
	}

	override void need_redraw() {
		gtk_widget_queue_draw(cast(GtkWidget*)drawing_area);
	}

	override void show_mouse_pos(double x, double y, double z) {
		mouse_pos[0] = x;
		mouse_pos[1] = y;
		mouse_pos[2] = z;
		gtk_widget_queue_draw(cast(GtkWidget*)mouse_pos_drawing_area);
	}
	override void show_value(double value, string itemname) {
		mouse_itemname = itemname;
		mouse_value    = value;
	}
	override void set_text_size(int s) {
		cairo_set_font_size(cr, s);
	}

	override void text_extent(string str, out double w, out double h) {
		//cairo_text_extents (cairo_t *cr, const char *utf8, cairo_text_extents_t *extents);.
		cairo_text_extents_t cte;
		import std.string, std.typecons;
		auto strz = cast(char*)str.dup.toStringz;
		cairo_text_extents(cr, strz, &cte);
		w=cte.width;
		h=cte.height;
	}
	override void text(double x, double y, string str) {
		import std.string, std.typecons;
		auto strz = cast(char*)str.dup.toStringz;
		cairo_text_extents_t cte;
		cairo_text_extents(cr, strz, &cte);
		cairo_move_to(cr, x, y); 
		cairo_show_text(cr, strz);
	}

}

// Generic properties editor - builds its widgets purely from the selected
// item's Data struct via item.d's @SERIALIZE+@EDITABLE introspection (see
// item.d's FieldVisitor/HasProperties/visitEditableFields for how a Data
// struct opts a field in). Ported from graphics_gtk.d's own
// PropertiesFieldVisitor. Not a singleton: several of these can be open at
// once, one per inspected item.
import item;
class PropertiesFieldVisitor : FieldVisitor {
	GtkBox* container;
	Item item;
	int count = 0;
	this(GtkBox* c, Item it) { container = c; item = it; }

	// called after any field edit - bumps the item's version (without touching its data, so
	// visualizers that cache by version pick up the change) and redraws. We don't know which
	// window(s), if any, currently show this item, so just redraw all of them; this only runs
	// on an explicit user edit in the properties window, not on every frame, so it's cheap
	// enough to not special-case.
	static void commit(Item item) {
		import graphics; // for Visual
		auto visual = cast(Visual)item;
		if (visual !is null) visual.overrideVersion(visual.getVersion()+1);
		import fairy;
		fairy.redraw_windows();
	}
	private GtkBox* add_row(string name) {
		auto row = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
		auto label = cast(GtkLabel*)gtk_label_new(name.toStringz);
		gtk_label_set_width_chars(label, 14);
		gtk_label_set_xalign(label, 0);
		gtk_box_append(row, cast(GtkWidget*)label);
		gtk_box_append(container, cast(GtkWidget*)row);
		return row;
	}
	// GtkSpinButton (and the GtkAdjustment backing it) doesn't cope well with a range anywhere
	// near +-double.max/long.max/ulong.max -- observed as the widget rendering as a solid black
	// rectangle instead of the usual entry+arrows. A bound this generous is already far outside
	// any value a Data struct field in this project actually holds, while staying comfortably
	// inside GtkAdjustment's own working range.
	private enum double SPIN_RANGE = 1e15;

	// context objects carrying the raw field pointer (and the owning Item,
	// for commit()) across to each widget's own static callback - "static
	// class" so they don't implicitly capture this outer PropertiesFieldVisitor.
	static class IntContext    { int*    ptr; Item item; this(int* p, Item it)    { ptr=p; item=it; } }
	static class LongContext   { long*   ptr; Item item; this(long* p, Item it)   { ptr=p; item=it; } }
	static class UlongContext  { ulong*  ptr; Item item; this(ulong* p, Item it)  { ptr=p; item=it; } }
	static class DoubleContext { double* ptr; Item item; this(double* p, Item it) { ptr=p; item=it; } }
	static class BoolContext   { bool*   ptr; Item item; this(bool* p, Item it)   { ptr=p; item=it; } }
	static class StringContext { string* ptr; Item item; this(string* p, Item it) { ptr=p; item=it; } }

	override void field(string name, ref int value) {
		++count;
		auto row = add_row(name);
		auto spin = cast(GtkSpinButton*)gtk_spin_button_new_with_range(cast(double)int.min, cast(double)int.max, 1);
		gtk_spin_button_set_value(spin, value);
		extern(C) static void changed(GtkSpinButton* self, gpointer user_data) {
			auto ctx = cast(IntContext)user_data;
			*ctx.ptr = gtk_spin_button_get_value_as_int(self);
			commit(ctx.item);
		}
		g_signal_connect(spin, "value-changed", &changed, cast(void*)new IntContext(&value, item));
		gtk_box_append(row, cast(GtkWidget*)spin);
	}
	override void field(string name, ref long value) {
		++count;
		auto row = add_row(name);
		auto spin = cast(GtkSpinButton*)gtk_spin_button_new_with_range(-SPIN_RANGE, SPIN_RANGE, 1);
		gtk_spin_button_set_value(spin, cast(double)value);
		extern(C) static void changed(GtkSpinButton* self, gpointer user_data) {
			auto ctx = cast(LongContext)user_data;
			*ctx.ptr = cast(long)gtk_spin_button_get_value(self);
			commit(ctx.item);
		}
		g_signal_connect(spin, "value-changed", &changed, cast(void*)new LongContext(&value, item));
		gtk_box_append(row, cast(GtkWidget*)spin);
	}
	override void field(string name, ref ulong value) {
		++count;
		auto row = add_row(name);
		auto spin = cast(GtkSpinButton*)gtk_spin_button_new_with_range(0.0, SPIN_RANGE, 1);
		gtk_spin_button_set_value(spin, cast(double)value);
		extern(C) static void changed(GtkSpinButton* self, gpointer user_data) {
			auto ctx = cast(UlongContext)user_data;
			*ctx.ptr = cast(ulong)gtk_spin_button_get_value(self);
			commit(ctx.item);
		}
		g_signal_connect(spin, "value-changed", &changed, cast(void*)new UlongContext(&value, item));
		gtk_box_append(row, cast(GtkWidget*)spin);
	}
	override void field(string name, ref double value) {
		++count;
		auto row = add_row(name);
		auto spin = cast(GtkSpinButton*)gtk_spin_button_new_with_range(-SPIN_RANGE, SPIN_RANGE, 1);
		gtk_spin_button_set_digits(spin, 6);
		gtk_spin_button_set_value(spin, value);
		extern(C) static void changed(GtkSpinButton* self, gpointer user_data) {
			auto ctx = cast(DoubleContext)user_data;
			*ctx.ptr = gtk_spin_button_get_value(self);
			commit(ctx.item);
		}
		g_signal_connect(spin, "value-changed", &changed, cast(void*)new DoubleContext(&value, item));
		gtk_box_append(row, cast(GtkWidget*)spin);
	}
	override void field(string name, ref bool value) {
		++count;
		auto row = add_row(name);
		auto check = cast(GtkCheckButton*)gtk_check_button_new();
		gtk_check_button_set_active(check, value);
		extern(C) static void toggled(GtkCheckButton* self, gpointer user_data) {
			auto ctx = cast(BoolContext)user_data;
			*ctx.ptr = gtk_check_button_get_active(self) ? true : false;
			commit(ctx.item);
		}
		g_signal_connect(check, "toggled", &toggled, cast(void*)new BoolContext(&value, item));
		gtk_box_append(row, cast(GtkWidget*)check);
	}
	override void field(string name, ref string value) {
		++count;
		auto row = add_row(name);
		auto entry = cast(GtkEntry*)gtk_entry_new();
		gtk_editable_set_text(cast(GtkEditable*)entry, value.toStringz);
		gtk_widget_set_hexpand(cast(GtkWidget*)entry, true);
		// commit on Enter, not on every keystroke, to avoid redrawing mid-typing
		extern(C) static void activated(GtkEntry* self, gpointer user_data) {
			auto ctx = cast(StringContext)user_data;
			import std.conv;
			*ctx.ptr = gtk_editable_get_text(cast(GtkEditable*)self).to!string;
			commit(ctx.item);
		}
		g_signal_connect(entry, "activate", &activated, cast(void*)new StringContext(&value, item));
		gtk_box_append(row, cast(GtkWidget*)entry);
	}
}

// Ported from graphics_gtk.d's own PropertiesWindow. Not a singleton
// (graphics_gtk4_native.d's ElderWindow/KeyboardShortcutWindow-style
// SingleWindow convention doesn't apply here): several can be open at
// once, one per inspected item.
class PropertiesWindow
{
	GtkWindow* window;
	GtkEventControllerKey* key_controller;

	this(GtkApplication* application, Item item, string itemname)
	{
		window = cast(GtkWindow*)gtk_application_window_new(application);
		gtk_window_set_title(window, ("properties: " ~ itemname).toStringz);

		key_controller = cast(GtkEventControllerKey*)gtk_event_controller_key_new();
		g_signal_connect(key_controller, "key-pressed", &key_pressed_callback, cast(void*)this);
		gtk_widget_add_controller(cast(GtkWidget*)window, cast(GtkEventController*)key_controller);

		auto box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
		auto has_properties = cast(HasProperties)item;
		int count = 0;
		if (has_properties !is null) {
			auto visitor = new PropertiesFieldVisitor(box, item);
			has_properties.visitEditableFields(visitor);
			count = visitor.count;
		}
		if (has_properties is null || count == 0) {
			gtk_box_append(box, gtk_label_new("(this item has no editable properties)".toStringz));
		}

		auto scrolled = cast(GtkScrolledWindow*)gtk_scrolled_window_new();
		gtk_scrolled_window_set_propagate_natural_width(scrolled, true);
		gtk_scrolled_window_set_propagate_natural_height(scrolled, true);
		gtk_scrolled_window_set_child(scrolled, cast(GtkWidget*)box);
		gtk_window_set_child(window, cast(GtkWidget*)scrolled);

		gtk_window_present(window);
	}

	extern(C) static gboolean key_pressed_callback(GtkEventControllerKey* controller,
		guint keyval, guint keycode, GdkModifierType state, gpointer user_data)
	{
		bool ctrl = (state & GDK_CONTROL_MASK) != 0;
		if (!ctrl) return false;
		auto self = cast(PropertiesWindow)user_data;
		if (keyval == 'w') { gtk_window_close(self.window); return true; }
		if (keyval == 'q') { import ui; ui.quit(); return true; }
		return false;
	}
}

// Ported from graphics_gtk.d's own KeyboardShortcutWindow. Singleton, same
// convention as ElderWindow's own open_or_present().
class KeyboardShortcutWindow
{
	static KeyboardShortcutWindow instance = null;
	static void open_or_present(GtkApplication* application)
	{
		if (instance is null) instance = new KeyboardShortcutWindow(application);
		else                  gtk_window_present(instance.window);
	}

	GtkWindow* window;
	GtkEventControllerKey* key_controller;

	private static GtkLabel* monospace_row(string text) {
		auto label = cast(GtkLabel*)gtk_label_new(null);
		gtk_label_set_markup(label, ("<span font_desc='Monospace 12'>" ~ text ~ "</span>").toStringz);
		gtk_label_set_xalign(label, 0);
		return label;
	}

	this(GtkApplication* application)
	{
		window = cast(GtkWindow*)gtk_application_window_new(application);
		gtk_window_set_title(window, "keyboard shortcuts".toStringz);
		g_signal_connect(window, "hide", &hide_callback, cast(void*)this);

		key_controller = cast(GtkEventControllerKey*)gtk_event_controller_key_new();
		g_signal_connect(key_controller, "key-pressed", &key_pressed_callback, cast(void*)this);
		gtk_widget_add_controller(cast(GtkWidget*)window, cast(GtkEventController*)key_controller);

		auto box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		gtk_box_append(box, cast(GtkWidget*)monospace_row(" key       action                                                                        "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("-----------------------------------------------------------------------------------------"));
		gtk_box_append(box, cast(GtkWidget*)monospace_row(" Ctrl-n    open new window                                                               "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row(" Ctrl-w    close window                                                                  "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row(" Ctrl-q    quit program                                                                  "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   u       update content                                                                "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   p       toggle poll mode (aka auto update)                                            "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   f       fit viewport to content                                                       "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   x       toggle auto fit mode on x axis                                                "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   y       toggle auto fit mode on y axis                                                "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   z       toggle auto fit mode on z axis                                                "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   l       toggle logscale mode (affects y or z axis)                                    "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   g       toggle grid                                                                   "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   i       toggle fill mode for 1D histograms                                            "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   t       toggle statistics display for 1D histograms                                   "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   m       toggle zoom mode (only filled bins are considered when fitting the viewport)  "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   o       overlay mode (no tiling, all histograms are drawn on top of each other)       "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   r       row-major mode                                                                "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   c       column-major mode                                                             "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row(" 1...9     set number of rows/columns in row-/column-major mode                          "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("   b       toggle color bar                                                              "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row(" a,s,d,w   navigate the viewport                                                         "));
		gtk_box_append(box, cast(GtkWidget*)monospace_row("  e,q      zoom in/out                                                                   "));
		gtk_window_set_child(window, cast(GtkWidget*)box);

		gtk_window_present(window);
	}

	extern(C) static void hide_callback(GtkWidget* widget, gpointer user_data) {
		KeyboardShortcutWindow.instance = null;
	}
	extern(C) static gboolean key_pressed_callback(GtkEventControllerKey* controller,
		guint keyval, guint keycode, GdkModifierType state, gpointer user_data)
	{
		bool ctrl = (state & GDK_CONTROL_MASK) != 0;
		if (!ctrl) return false;
		auto self = cast(KeyboardShortcutWindow)user_data;
		if (keyval == 'w') { gtk_window_close(self.window); return true; }
		if (keyval == 'q') { import ui; ui.quit(); return true; }
		return false;
	}
}

// Ported from graphics_gtk.d's own AboutWindow. Singleton, same convention
// as ElderWindow's own open_or_present().
class AboutWindow
{
	static AboutWindow instance = null;
	static void open_or_present(GtkApplication* application)
	{
		if (instance is null) instance = new AboutWindow(application);
		else                  gtk_window_present(instance.window);
	}

	GtkWindow* window;
	GtkEventControllerKey* key_controller;

	this(GtkApplication* application)
	{
		window = cast(GtkWindow*)gtk_application_window_new(application);
		gtk_window_set_title(window, "about fairy".toStringz);
		g_signal_connect(window, "hide", &hide_callback, cast(void*)this);

		key_controller = cast(GtkEventControllerKey*)gtk_event_controller_key_new();
		g_signal_connect(key_controller, "key-pressed", &key_pressed_callback, cast(void*)this);
		gtk_widget_add_controller(cast(GtkWidget*)window, cast(GtkEventController*)key_controller);

		auto box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
		static immutable string[] lines = [
			"",
			"Fairy: Flexible Analysis of Ionizing Radiation Yields",
			"Copyright (C) 2019-2026 Michael Reese",
			"License GPLv3+: GNU GPL version 3 or later <https://gnu.org/licenses/gpl.html>",
			"",
			"This program is free software: you can redistribute it and/or modify",
			"it under the terms of the GNU General Public License as published by",
			"the Free Software Foundation, either version 3 of the License, or",
			"(at your option) any later version.",
			"",
			"This program is distributed in the hope that it will be useful,",
			"but WITHOUT ANY WARRANTY; without even the implied warranty of",
			"MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the",
			"GNU General Public License for more details.",
			"",
		];
		foreach (line; lines) gtk_box_append(box, gtk_label_new(line.toStringz));
		gtk_window_set_child(window, cast(GtkWidget*)box);

		gtk_window_present(window);
	}

	extern(C) static void hide_callback(GtkWidget* widget, gpointer user_data) {
		AboutWindow.instance = null;
	}
	extern(C) static gboolean key_pressed_callback(GtkEventControllerKey* controller,
		guint keyval, guint keycode, GdkModifierType state, gpointer user_data)
	{
		bool ctrl = (state & GDK_CONTROL_MASK) != 0;
		if (!ctrl) return false;
		auto self = cast(AboutWindow)user_data;
		if (keyval == 'w') { gtk_window_close(self.window); return true; }
		if (keyval == 'q') { import ui; ui.quit(); return true; }
		return false;
	}
}

version(elder) {

// =======================================================================
// Elder control window - ported from graphics_gtk.d's own ElderWindow.
//
// graphics_gtk.d's own class has a `version(gtk3) { ... } else { //
// nothing yet for gtk4 }` split - its own GTK4-via-GtkD branch was
// NEVER implemented, so there is no existing GTK4 reference to copy
// from, here or there. This port is written directly against that
// file's GTK3 branch's own CONTROL FLOW (what ui.elder() calls happen,
// in what order, gating which buttons/labels) - none of that is
// GTK-version-specific, so none of it needed rethinking - only the
// WIDGET code itself (GtkFileChooserButton has no GTK4 equivalent at
// all, GtkRadioButton/the old signal-based Timeout API are gone too)
// had to be written fresh, against this file's own already-established
// native-GTK4-via-ImportC idioms (g_signal_connect(), extern(C) static
// callbacks, g_timeout_add(), GtkFileChooserDialog - all already used
// elsewhere in this same file for MainWindow's own "open/save session"
// actions and MyPlotWidget's own keyboard handling, reused here
// directly instead of inventing a second convention).
//
// One behavioral simplification from the original: the GTK3 version
// recomputes "what should every label/button say" separately in FOUR
// places (the constructor's own initial setup, and each of the three
// button handlers, plus a fifth copy in the periodic status poll) -
// refresh_from_status() below is that logic, written ONCE and called
// from all of them, rather than kept duplicated four times over. The
// actual mapping (which status shows which label, enables which
// button) is unchanged line for line.
class ElderWindow
{
	import elder_support;

	static ElderWindow instance = null;

	// Singleton, same convention graphics_gtk.d's own SingleWindow(T)
	// template uses for every auxiliary window (KeyboardShortcutWindow,
	// AboutWindow, this one, ...): open the one instance if none
	// exists yet, otherwise just raise the existing one.
	static void open_or_present(GtkApplication* application)
	{
		if (instance is null)
			instance = new ElderWindow(application);
		else
			gtk_window_present(instance.window);
	}

	// Called by Gtk4NativeGui.save_and_close_elder_window()
	// (ElderWindowOwner's own doc comment in graphics.d has the full
	// "why") - right before ui.d's session_close() writes the
	// .session file, so it captures wherever the user actually left
	// this window, not just wherever it happened to be when first
	// opened. Destroying the window fires hide_callback below, which
	// (correctly, for an ORDINARY user-initiated close) sets
	// elder_support.state.winopen = false - but this isn't an
	// ordinary close, it's "about to write a session file that should
	// still remember this window was open", so winopen is set back to
	// true right after, overriding that.
	static void save_and_close()
	{
		if (instance is null) return;
		instance.save_geometry();
		// Stop the timers *before* destroying the window, directly here -
		// don't just rely on hide_callback() doing it: gtk_window_destroy()
		// is a direct, forceful widget teardown, not a "close" (the thing
		// gtk_window_set_hide_on_close() actually intercepts), and it turns
		// out not to reliably fire the "hide" signal this used to assume
		// it did, making hide_callback() alone insufficient for exactly
        // this call path. stop_timers() is idempotent, so hide_callback()
		// (if it does still run as part of the destroy, or for the
		// ordinary close-button path) calling it again is harmless.
		instance.stop_timers();
		gtk_window_destroy(instance.window);
		elder_support.state.winopen = true;
		// Same reasoning as stop_timers() above, for the other thing
		// hide_callback() can't be relied on to do here: without this,
		// `instance` keeps pointing at the now-destroyed window, so the
		// next open_or_present() call (the "Elder" button, or
		// session_open()'s own reopen-if-it-was-open check right after
		// this session's .session file gets written) takes the "already
		// open, just raise it" branch and calls gtk_window_present() on a
		// destroyed GtkWindow instead of creating a fresh one - silently
		// doing nothing, so the button or the automatic reopen appears to
		// just not work. Setting this to null again later, if
		// hide_callback() does still fire as part of the destroy, is
		// harmless.
		instance = null;
	}

	// Cancels both periodic polls below - see hide_callback()'s own comment
	// for why this is essential, not just tidy cleanup. Idempotent (safe to
	// call more than once, e.g. from both save_and_close() and
	// hide_callback()): g_source_remove() on an already-removed id would
	// otherwise itself log a critical.
	void stop_timers()
	{
		if (status_timeout_id != 0) { g_source_remove(status_timeout_id); status_timeout_id = 0; }
		if (rate_timeout_id   != 0) { g_source_remove(rate_timeout_id);   rate_timeout_id   = 0; }
	}

	GtkWindow*                window;
	GtkHeaderBar*             header_bar;
	GtkEventControllerKey*    key_controller;
	GtkEntry*                 config_file_entry;
	GtkButton*                config_file_choose_button;
	GtkEntry*                 mbs_source_entry;
	GtkButton*                mbs_source_choose_button;
	GtkButton*                start_button;
	GtkButton*                pause_button;
	GtkButton*                stop_button;
	GtkLabel*                 status_label;
	GtkLabel*                 rate_label;

	// IDs of the two periodic g_timeout_add() polls below, so hide_callback()
	// can cancel them - see its own comment for why this is essential, not
	// just tidy cleanup.
	uint status_timeout_id;
	uint rate_timeout_id;

	// Non-blocking "ask the background elder thread for its current
	// source/rate" bookkeeping - exactly elder_support's own
	// MsgGetCurrentSource/MsgGetRate request/reply pair, same
	// at-most-one-request-in-flight discipline graphics_gtk.d's own
	// check_and_update_status()/_rate_timeout use (never block this,
	// the GUI's own, thread on a reply that might not come this tick).
	int current_source_request_in_flight = 0;
	string active_source;
	int rate_request_in_flight = 0;

	this(GtkApplication* application)
	{
		elder_support.state.winopen = true;

		window = cast(GtkWindow*)gtk_application_window_new(application);
		gtk_window_set_title(window, "Elder".toStringz);
		gtk_window_set_default_size(window, 100, 100);

		// Give this window its own GtkHeaderBar, same as MainWindow's
		// own windows - client-side decoration, so the window manager
		// draws no titlebar/border of its own around it. Pragmatic
		// fix for the position-restore offset: the X11 position
		// workaround below (set_window_position(), shared with
		// MainWindow) has no public API to account for a window
		// manager's own decoration size, and MainWindow's windows
		// only ever worked with this workaround because CSD leaves
		// them with no WM-drawn frame to be off by in the first
		// place - so matching that here (instead of trying to
		// compensate for an arbitrary WM's own frame extents) sidesteps
		// the problem entirely.
		header_bar = cast(GtkHeaderBar*)gtk_header_bar_new();
		gtk_header_bar_set_title_widget(header_bar, gtk_label_new("Elder".toStringz));
		gtk_header_bar_set_show_title_buttons(header_bar, true);
		gtk_window_set_titlebar(window, cast(GtkWidget*)header_bar);
		// Hidden, not destroyed, on close - same convention
		// MainWindow's own windows use - so instance's own "hide"
		// handler below (which drops the singleton, matching
		// SingleWindow(T)'s own addOnHide behavior) is the only place
		// that ever needs to run.
		gtk_window_set_hide_on_close(window, true);
		g_signal_connect(window, "hide",    &hide_callback,    cast(void*)this);
		g_signal_connect(window, "realize", &realize_callback, cast(void*)this);

		key_controller = cast(GtkEventControllerKey*)gtk_event_controller_key_new();
		g_signal_connect(key_controller, "key-pressed", &key_pressed_callback, cast(void*)this);
		gtk_widget_add_controller(cast(GtkWidget*)window, cast(GtkEventController*)key_controller);

		auto box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);

		// --- elder toplevel config file ---
		auto config_file_box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		gtk_box_append(config_file_box, gtk_label_new(" Elder toplevel config file: "));
		config_file_entry = cast(GtkEntry*)gtk_entry_new();
		gtk_editable_set_editable(cast(GtkEditable*)config_file_entry, false);
		gtk_box_append(config_file_box, cast(GtkWidget*)config_file_entry);
		config_file_choose_button = cast(GtkButton*)gtk_button_new_with_label("Choose...");
		g_signal_connect(config_file_choose_button, "clicked", &config_file_choose_clicked_callback, cast(void*)this);
		gtk_box_append(config_file_box, cast(GtkWidget*)config_file_choose_button);
		gtk_box_append(box, cast(GtkWidget*)config_file_box);

		// Only meaningful when fairy itself supplies the raw data
		// (elder_support.d's own module doc comment, "mbsSources
		// given" bullet) - a self-contained config (its own `source`
		// statement) needs none of this; leaving it empty drives that
		// path instead (ui.elder()'s own doc comment: "omit to drive
		// a self-contained `source`-declaring config").
		auto mbs_source_box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		gtk_box_append(mbs_source_box, gtk_label_new(" MBS Source: "));
		mbs_source_entry = cast(GtkEntry*)gtk_entry_new();
		gtk_box_append(mbs_source_box, cast(GtkWidget*)mbs_source_entry);
		mbs_source_choose_button = cast(GtkButton*)gtk_button_new_with_label("Choose file");
		g_signal_connect(mbs_source_choose_button, "clicked", &mbs_source_choose_clicked_callback, cast(void*)this);
		gtk_box_append(mbs_source_box, cast(GtkWidget*)mbs_source_choose_button);
		gtk_box_append(box, cast(GtkWidget*)mbs_source_box);

		// --- acquisition control ---
		auto control_box = cast(GtkBox*)gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
		gtk_box_append(control_box, gtk_label_new(" Acquisition Control: "));
		start_button = cast(GtkButton*)gtk_button_new_with_label("start");
		g_signal_connect(start_button, "clicked", &start_clicked_callback, cast(void*)this);
		gtk_box_append(control_box, cast(GtkWidget*)start_button);
		pause_button = cast(GtkButton*)gtk_button_new_with_label("pause");
		g_signal_connect(pause_button, "clicked", &pause_clicked_callback, cast(void*)this);
		gtk_box_append(control_box, cast(GtkWidget*)pause_button);
		stop_button = cast(GtkButton*)gtk_button_new_with_label("stop");
		g_signal_connect(stop_button, "clicked", &stop_clicked_callback, cast(void*)this);
		gtk_box_append(control_box, cast(GtkWidget*)stop_button);
		gtk_box_append(box, cast(GtkWidget*)control_box);

		gtk_box_append(box, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));

		status_label = cast(GtkLabel*)gtk_label_new(" Stopped ");
		// GtkWidget's own default halign is CENTER - harmless for the
		// rows above (each already fills its own width with an entry/
		// button), but visibly centers these two bare labels once the
		// window is wider than their own text. GTK_ALIGN_START left-
		// aligns the WIDGET within the box's width (gtk_label_set_xalign()
		// would instead only affect how the text sits within the
		// label's own natural size, which is a no-op here).
		gtk_widget_set_halign(cast(GtkWidget*)status_label, GTK_ALIGN_START);
		gtk_box_append(box, cast(GtkWidget*)status_label);

		rate_label = cast(GtkLabel*)gtk_label_new(" Rate(evt/s) = 0");
		gtk_widget_set_halign(cast(GtkWidget*)rate_label, GTK_ALIGN_START);
		gtk_box_append(box, cast(GtkWidget*)rate_label);

		gtk_window_set_child(window, cast(GtkWidget*)box);

		refresh_from_status();

		status_timeout_id = g_timeout_add(1000, &status_timeout_callback, cast(gpointer)this);
		rate_timeout_id   = g_timeout_add(100,  &rate_timeout_callback,   cast(gpointer)this);

		gtk_window_present(window);

		// The "realize" handler above fires too early to actually
		// stick: whatever the window manager does as PART OF
		// gtk_window_present()'s own mapping (its own default/
		// cascading placement) runs AFTER realize and overwrites it -
		// confirmed directly (the window landed in a different place
		// every single run, exactly as if realize_callback's own
		// move were simply never there). MainWindow's own constructor
		// already works around this the identical way: move it AGAIN,
		// explicitly, right after present() - same set_window_position()
		// X11 workaround, just called a second time, later, so this
		// one is the one that actually wins.
		if (gdk_is_x11_display(gdk_display_get_default()))
			set_window_position(window, elder_support.state.winpos_x, elder_support.state.winpos_y);
	}

	extern(C) static void hide_callback(GtkWidget* widget, gpointer user_data)
	{
		// Cancel both periodic polls before dropping the instance - without
		// this, g_timeout_add's own internal reference to `self` is a raw
		// pointer the D GC knows nothing about, so once nothing else in
		// D-tracked memory still points to this ElderWindow (right after
		// the `instance = null` below), the GC is free to reclaim it -
		// while the two timers keep firing every 1000ms/100ms forever,
		// calling gtk_label_set_text() etc. on fields of an object that
		// may already be collected or reused. Observed as exactly this:
		// a "gtk_label_set_text: assertion 'GTK_IS_LABEL (self)' failed"
		// critical, or an outright segfault, nondeterministically some
		// time after closing this window. stop_timers() is idempotent, so
		// this is harmless even when save_and_close() (the session_close()
		// path) already called it directly before destroying the window.
		auto self = cast(ElderWindow)user_data;
		self.stop_timers();
		elder_support.state.winopen = false;
		ElderWindow.instance = null;
	}

	extern(C) static void realize_callback(GtkWidget* widget, gpointer user_data)
	{
		set_window_position(cast(GtkWindow*)widget, elder_support.state.winpos_x, elder_support.state.winpos_y);
	}

	extern(C) static gboolean key_pressed_callback(GtkEventControllerKey* controller,
		guint keyval, guint keycode, GdkModifierType state, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		bool ctrl = (state & GDK_CONTROL_MASK) != 0;
		if (!ctrl) return false;
		if (keyval == 'w') { gtk_window_close(self.window); return true; }
		if (keyval == 'q') { import ui; ui.quit(); return true; }
		return false;
	}

	extern(C) static void config_file_choose_clicked_callback(GtkButton* button, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		GtkWidget* dialog = gtk_file_chooser_dialog_new("Choose elder config file", self.window,
			GTK_FILE_CHOOSER_ACTION_OPEN, "Open", GTK_RESPONSE_ACCEPT, null);
		gtk_window_present(cast(GtkWindow*)dialog);
		g_signal_connect(dialog, "response", &config_file_response_callback, cast(void*)self);
	}
	extern(C) static void config_file_response_callback(GtkDialog* dialog, int response, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		if (response == GTK_RESPONSE_ACCEPT) {
			auto chooser = cast(GtkFileChooser*)dialog;
			GFile* file = gtk_file_chooser_get_file(chooser);
			import std.conv : to;
			string pathname = g_file_get_path(file).to!string;
			gtk_editable_set_text(cast(GtkEditable*)self.config_file_entry, pathname.toStringz);
			g_object_unref(file);
			import ui;
			ui.elder("config", pathname);
		}
		gtk_window_destroy(cast(GtkWindow*)dialog);
	}

	extern(C) static void mbs_source_choose_clicked_callback(GtkButton* button, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		GtkWidget* dialog = gtk_file_chooser_dialog_new("Choose MBS source files", self.window,
			GTK_FILE_CHOOSER_ACTION_OPEN, "Open", GTK_RESPONSE_ACCEPT, null);
		auto chooser = cast(GtkFileChooser*)dialog;
		gtk_file_chooser_set_select_multiple(chooser, true);
		auto filter = cast(GtkFileFilter*)gtk_file_filter_new();
		gtk_file_filter_add_pattern(filter, "*.lmd");
		gtk_file_filter_add_pattern(filter, "*.lmd.gz");
		gtk_file_filter_set_name(filter, "*.lmd, *.lmd.gz");
		gtk_file_chooser_add_filter(chooser, filter);
		gtk_window_present(cast(GtkWindow*)dialog);
		g_signal_connect(dialog, "response", &mbs_source_response_callback, cast(void*)self);
	}
	extern(C) static void mbs_source_response_callback(GtkDialog* dialog, int response, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		if (response == GTK_RESPONSE_ACCEPT) {
			auto chooser = cast(GtkFileChooser*)dialog;
			GListModel* files = gtk_file_chooser_get_files(chooser);
			import std.conv : to;
			import std.file : getcwd;
			import std.string : startsWith;
			import std.array : join;
			string cwd = getcwd();
			string[] filenames;
			uint n = g_list_model_get_n_items(files);
			foreach (i; 0 .. n) {
				GFile* f = cast(GFile*) g_list_model_get_item(files, i);
				string path = g_file_get_path(f).to!string;
				if (path.startsWith(cwd ~ "/")) path = path[cwd.length + 1 .. $];
				filenames ~= path;
				g_object_unref(f);
			}
			g_object_unref(files);
			elder_support.state.sourcename.length = 0;
			import ui;
			ui.elder("source", null, null, filenames);
			gtk_editable_set_text(cast(GtkEditable*)self.mbs_source_entry, filenames.join(" ").toStringz);
		}
		gtk_window_destroy(cast(GtkWindow*)dialog);
	}

	extern(C) static void start_clicked_callback(GtkButton* button, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		import ui, std.string, std.path, std.conv;
		try {
			string config_filename = gtk_editable_get_text(cast(GtkEditable*)self.config_file_entry).to!string.strip();
			string[] sources = gtk_editable_get_text(cast(GtkEditable*)self.mbs_source_entry).to!string.strip().split();
			string source;
			string[] more_sources;
			if (sources.length > 0) {
				source = sources[0];
				more_sources = sources[1 .. $];
			}
			auto status = ui.elder("status");
			if (status == "stopped") {
				ui.elder("start", relativePath(config_filename), source, more_sources);
			} else if (status == "running" || status == "paused" || status == "done") {
				ui.elder("restart", relativePath(config_filename), source, more_sources);
			}
			self.refresh_from_status();
		} catch (Exception e) {
			import std.stdio; writeln("start button error: ", e.msg);
		}
	}

	extern(C) static void pause_clicked_callback(GtkButton* button, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		import ui;
		try {
			auto status = ui.elder("status");
			if (status == "paused")  ui.elder("continue");
			if (status == "running") ui.elder("pause");
		} catch (Exception e) {}
		self.refresh_from_status();
	}

	extern(C) static void stop_clicked_callback(GtkButton* button, gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		import ui;
		try { ui.elder("stop"); } catch (Exception e) {}
		self.refresh_from_status();
	}

	extern(C) static gboolean status_timeout_callback(gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		try { self.refresh_from_status(); } catch (Exception e) {}
		return true; // keep polling
	}

	extern(C) static gboolean rate_timeout_callback(gpointer user_data)
	{
		auto self = cast(ElderWindow)user_data;
		import std.concurrency, std.datetime, std.conv;
		if (elder_support.running && (self.rate_request_in_flight == 0)) {
			elder_support.tid.send(MsgGetRate());
			++self.rate_request_in_flight;
		}
		if (self.rate_request_in_flight > 0) {
			double rate_result = 0.0;
			if (receiveTimeout(0.msecs, (MsgRate msg) { rate_result = msg.rate; })) {
				gtk_label_set_text(self.rate_label, (" Rate(evt/s) = " ~ rate_result.to!string).toStringz);
				--self.rate_request_in_flight;
			}
		}
		if (!elder_support.running)
			gtk_label_set_text(self.rate_label, " Rate(evt/s) = 0");
		return true; // keep polling
	}

	// elder_support's own "status" (stopped/running/done/paused) drives
	// every label/button in this window - graphics_gtk.d's own
	// check_and_update_status() has the full mapping this mirrors,
	// line for line; this class's own doc comment explains why this
	// is written once and shared, instead of kept duplicated per
	// call site the way the original has it.
	void refresh_from_status()
	{
		import ui, std.path, std.concurrency, std.datetime;

		string status;
		try { status = ui.elder("status"); } catch (Exception e) { return; }

		if (status == "running") {
			// don't call ui.elder("current") directly - it may block;
			// ask the background thread non-blockingly instead, same
			// as graphics_gtk.d's own check_and_update_status().
			if (elder_support.running && (current_source_request_in_flight == 0)) {
				elder_support.tid.send(MsgGetCurrentSource());
				++current_source_request_in_flight;
			}
			if (current_source_request_in_flight > 0) {
				if (receiveTimeout(0.msecs, (MsgCurrentSource msg) { active_source = msg.name.dup; }))
					--current_source_request_in_flight;
			}
			gtk_label_set_text(status_label, active_source !is null ? (" Running      " ~ active_source).toStringz : " Running ");
			gtk_button_set_label(pause_button, "pause");
			gtk_button_set_label(start_button, "restart");
			gtk_widget_set_sensitive(cast(GtkWidget*)stop_button, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)pause_button, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_entry, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_choose_button, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)config_file_choose_button, false);
		}
		if (status == "done") {
			gtk_label_set_text(status_label, " Done ");
			gtk_button_set_label(pause_button, "pause");
			gtk_button_set_label(start_button, "restart");
			gtk_widget_set_sensitive(cast(GtkWidget*)stop_button, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)pause_button, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_entry, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_choose_button, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)config_file_choose_button, false);
		}
		if (status == "paused") {
			gtk_label_set_text(status_label, " Paused ");
			gtk_button_set_label(pause_button, "continue");
			gtk_widget_set_sensitive(cast(GtkWidget*)stop_button, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)pause_button, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_entry, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_choose_button, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)config_file_choose_button, false);
		}
		if (status == "stopped") {
			if (current_source_request_in_flight > 0) {
				receive((MsgCurrentSource msg) {});
				current_source_request_in_flight = 0;
			}
			gtk_label_set_text(status_label, " Stopped ");
			gtk_button_set_label(pause_button, "pause");
			gtk_button_set_label(start_button, "start");
			gtk_widget_set_sensitive(cast(GtkWidget*)stop_button, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)pause_button, false);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_entry, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)mbs_source_choose_button, true);
			gtk_widget_set_sensitive(cast(GtkWidget*)config_file_choose_button, true);
		}

		import std.conv : to;
		string configfile = absolutePath(ui.elder("config"));
		if (gtk_editable_get_text(cast(GtkEditable*)config_file_entry).to!string != configfile)
			gtk_editable_set_text(cast(GtkEditable*)config_file_entry, configfile.toStringz);
		string sources = ui.elder("source");
		if (sources !is null && gtk_editable_get_text(cast(GtkEditable*)mbs_source_entry).to!string != sources)
			gtk_editable_set_text(cast(GtkEditable*)mbs_source_entry, sources.toStringz);
	}

	// Called from Gtk4NativeGui.shutdown() - saves this window's own
	// position, same as graphics_gtk.d's own addOnShutdown block does
	// for ElderWindow (via GdkWindow.getFrameExtents() there; GTK4 has
	// no public API for reading a window's own position at all, same
	// reasoning as MainWindow.save_window()'s own doc comment, so this
	// reuses the SAME get_window_position_and_size() X11 workaround).
	void save_geometry()
	{
		int x, y, w, h;
		if (get_window_position_and_size(window, &x, &y, &w, &h)) {
			elder_support.state.winpos_x = x;
			elder_support.state.winpos_y = y;
		}
	}
}

} // version(elder)
