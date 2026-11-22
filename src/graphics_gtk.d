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

module graphics_gtk;
@trusted:

version(gtk3) {
	pragma(lib, "gtkd-3");
} 
version(gtk4) {
	pragma(lib, "gtkd-4");
} 


import graphics;

class GtkGui : Gui {

	import gtk.Application;
	import gtk.ApplicationWindow;
	import glib.Timeout;

	Timeout refresh_timeout;
	Application application = null;

	static MainWindow[string] main_windows;

	override void add_window(string name, ref CanvasProperties canvas) {
		main_windows[name] = new MainWindow(name, &canvas, application);
	}
	override void update_session() {
		import fairy;
		foreach(window_name, ref window; GtkGui.main_windows) window.header_bar.setTitle("fairy - " ~ fairy.session.name ~ " - " ~ window_name);
	}
	override void close_window(string name) {
		//import std.stdio;
		//writeln("close window ", name , "     all windows ", main_windows);
		if (name in main_windows) {
			main_windows[name].close();
			main_windows.remove(name);
		}
	}
	override void redraw_window(string name) {
		if (name in main_windows) {
			main_windows[name].plot_widget.plot_area.need_redraw();
		}
	}
	override void save_window(string name) { // copy window properties to canvas
		auto window = main_windows[name];
		version(gtk4) {
			GdkRectangle rect;
			window.window_toplevel_box.getAllocation(rect);
			window.canvas.width  = rect.width;
			window.canvas.height = rect.height+56;
		}
		version(gtk3) {
			import gdk.Window;
			import gdk.Rectangle;
			import gdk.c.types;
			GdkRectangle rectangle;
			auto gdk_window = window.getWindow();
			gdk_window.getFrameExtents(rectangle);
			window.canvas.xpos   = rectangle.x;
			window.canvas.ypos   = rectangle.y;
			window.canvas.width  = rectangle.width;
			window.canvas.height = rectangle.height;
			int width, height;
			window.getSize(width, height);
			int frame_size = window.canvas.width-width;
			window.canvas.width  -= frame_size;
			window.canvas.height -= frame_size;

			window.canvas.gui_paned_value = window.workspace.getPosition();

			////window.getPosition(window.canvas.xpos, window.canvas.ypos);
			//GdkRectangle header_rect;
			//window.header_bar.getAllocation(header_rect);
			//window.canvas.width  = rectangle.width;
			//window.canvas.height = rectangle.height;

		}
	}
	override void remove_item(string name) {
		foreach(window; main_windows) {
			window.item_view.removeItem(name);
			window.item_view.recompute_filter_visibility();
		}
	}
	override void add_item(string name) {
		foreach(window; main_windows) {
			window.item_view.addItem(name, null);
			window.item_view.recompute_filter_visibility();
		}
	}
	override void reset_item(string name) {
		foreach(window; main_windows) {
			window.plot_widget.plot_area.painter.reset_item_names ~= name;
		}
	}
	override void update_from_canvas(string name) {
		if (name in main_windows) {
			main_windows[name].update_from_canvas(); 
		}
	}

	override void loop() {
		// setup the application instance only if it is not already running
		if (application !is null) {
			import std.stdio;
			throw new Exception("Application already running");
			return;
		}

		// gtk_init() (which application.run() below triggers internally, via GtkApplication's
		// own startup handling) *terminates the whole process* if it cannot connect to a display
		// -- there is no D exception or signal to catch afterwards. gtk_init_check() is the
		// documented safe alternative: it attempts the same initialization but returns false
		// instead of aborting, so a missing display (e.g. when `-g` was NOT passed but there is
		// no X/Wayland session, such as over a plain ssh connection) can be handled gracefully.
		{
			import gtk.Main;
			string[] no_args;
			if (!Main.initCheck(no_args)) {
				import std.stdio, fairy;
				writeln("Error: could not start the graphical interface (no display available). Continuing without GUI -- type \"gui\" to retry once a display is available.");
				start_gui = false;
				return;
			}
		}

		// start it as NON_UNIQUE application. That means multiple independent
		// instances of this application can be started.
		import app;
		application = new gtk.Application.Application("de.risingedge.fairy", GApplicationFlags.NON_UNIQUE);


		import gio.Application;
		application.addOnActivate(
			delegate void(gio.Application.Application app) { 
				import fairy;
				static refresh_count = 0;
				// this prevents the application 
				//  from terminating if no GUI is pesent
				app.hold(); 
				immutable ulong refresh_period_ms = 20;
				refresh_timeout = new Timeout(refresh_period_ms, delegate bool() 
				{
					if(!fairy.running) application.quit();

					if (fairy.iterate(0)) {
						import std.stdio;
						stdout.write("fairy> ");
						stdout.flush();
					}
					++refresh_count;
					foreach(name, window; main_windows) {
						import ui;
						if ((!window.canvas.fastrefresh && window.canvas.autorefresh && !(refresh_count%50)) ||
							(window.canvas.fastrefresh && window.canvas.autorefresh && !(refresh_count%10)) ||
							(window.canvas.fastrefresh && !window.canvas.autorefresh) ) {
							// skip the (expensive) redraw if nothing displayed actually changed
							// since the last one -- see CanvasPainter.content_changed().
							if (window.plot_widget.plot_area.painter.content_changed()) {
								winrefresh(window.name);
							}
						}
					}
					if (refresh_count == 50) refresh_count = 0;
					return true;
				});

				foreach(name, ref canvas; session.windows) {
					add_window(name, canvas);
				}

				version(elderpt) {
					import elderpt;
					// uncomment this to create the elderpt window on gui startup if it was open before... but doesnt work yet
					if (elderpt.state.winopen) {  new SingleWindow!ElderPtWindow(application); }
				}
				version(elder) {
					import elder_support;
					// same as elderpt's own block just above - see its own comment
					if (elder_support.state.winopen) { new SingleWindow!ElderWindow(application); }
				}
			}
		);
		application.addOnShutdown(
			delegate void(gio.Application.Application app) {
				// save all canvas windows
				foreach(name; main_windows.byKey) save_window(name);
				import std.stdio;
				//stderr.writeln("Application shutdown");
				// save elderptwindow
				version(elderpt) {
					import elderpt;
					if (elderpt.state.winopen) {
						import gdk.Window;
						import gdk.Rectangle;
						import gdk.c.types;
						GdkRectangle rectangle;
						auto gdk_window = SingleWindow!ElderPtWindow.window.getWindow();
						gdk_window.getFrameExtents(rectangle);
						elderpt.state.winpos_x = rectangle.x;
						elderpt.state.winpos_y = rectangle.y;
					}
				}
				// save elder window - same as elderpt's own block just above
				version(elder) {
					import elder_support;
					if (elder_support.state.winopen) {
						import gdk.Window;
						import gdk.Rectangle;
						import gdk.c.types;
						GdkRectangle rectangle;
						auto gdk_window = SingleWindow!ElderWindow.window.getWindow();
						gdk_window.getFrameExtents(rectangle);
						elder_support.state.winpos_x = rectangle.x;
						elder_support.state.winpos_y = rectangle.y;
					}
				}
			}
		);

		string[] applicationArgs;
		auto result = application.run(applicationArgs);
		import std.stdio;
		writeln();
	}
}

// some gtk3/gtk4 compatibility/convenience functions
version(gtk3) 
{
	import gtk.Widget;
	void setChild(ParentWidget, ChildWidget)(ParentWidget p, ChildWidget ch) {
		p.add(ch);
	}

	// get int and string out of a treestore iterator
	import gtk.TreeStore, gtk.TreeIter;
	int getInt(TreeStore store , TreeIter iter, int column) {
		return store.getValue(iter,column).getInt();
	}
	string getString(TreeStore store , TreeIter iter, int column) {
		return store.getValue(iter,column).getString();
	}
	// g_value_get_int() asserts on a G_TYPE_BOOLEAN column (e.g. COLUMN_FILTER_VISIBLE) -- use this instead.
	bool getBool(TreeStore store , TreeIter iter, int column) {
		return store.getValue(iter,column).getBoolean();
	}
}
version(gtk4) {
	// get int and string out of a treestore iterator
	import gtk.TreeStore, gtk.TreeIter, gobject.Value;
	int getInt(TreeStore store , TreeIter iter, int column) {
		auto out_value = new Value;
		store.getValue(iter, column, out_value);
		return out_value.get!int();
	}
	string getString(TreeStore store , TreeIter iter, int column) {
		auto out_value = new Value;
		store.getValue(iter, column, out_value);
		return out_value.get!string();
	}
	// g_value_get_int() asserts on a G_TYPE_BOOLEAN column (e.g. COLUMN_FILTER_VISIBLE) -- use this instead.
	bool getBool(TreeStore store , TreeIter iter, int column) {
		auto out_value = new Value;
		store.getValue(iter, column, out_value);
		return out_value.get!bool();
	}
}


string fixWindowsPaths(string path) {
	version(Windows){
		string result;
		foreach(ref ch; path) {
			if (ch == '\\') {
				result ~= '/';
			} else {
				result ~= ch;
			}
		}
		return result;
	} else {
		return path;
	}
}

// If path is inside the current working directory, returns it relative to cwd (so it doesn't
// end up nested under a top-level "/" folder in the item view); otherwise returns it unchanged
// (chompPrefix is a no-op when the prefix doesn't match, so this naturally falls back to the
// absolute path for files outside pwd).
string relative_to_cwd_if_local(string path) {
	import std.file, std.string;
	auto cwd = getcwd().fixWindowsPaths();
	return path.fixWindowsPaths().chompPrefix(cwd~"/");
}

import gio.SimpleAction;
import glib.Variant;

import gtk.Application;
import gtk.ApplicationWindow;

// control the number of instances of a given ApplicationWindow
// such that only one window can be open at a time
class SingleWindow(WindowClass) 
{
	static WindowClass window = null;
	this(Application application) {
		if (window is null) {
			window = new WindowClass(application);
			import gtk.Widget;
			window.addOnHide(delegate(Widget widget){ window = null; });
		} else {
			// rise window if it is already open
			version (gtk3) {
				window.present();
				window.setKeepAbove(true);
				window.setKeepAbove(false);

			}
		}
	}
}

class MainWindow : ApplicationWindow
{
private:
	CanvasProperties *canvas;

	import gtk.Frame;
	import gtk.Button;
	import gtk.HeaderBar;
	import gtk.Paned;
	import gtk.Widget;
	import gtk.Box;
	import gtk.Label;
	import gtk.Button;
	import gtk.ScrolledWindow;
	import gtk.PopoverMenu;
	import gtk.Popover;
	import gdk.Cursor;
	//version(gtk3) {
		import gio.Menu;
		import gio.MenuItem;
	//}
	//version(gtk4) {
	//	import gio.MenuItem;
	//}

	const int min_width  = 600;
	const int min_height = 400;
	int width  = 640;
	int height = 400;

	static int windowIndexCtr;
	string name;

	//Cursor cursor_normal;
	//Cursor cursor_window_resize_top_left;
	Box window_toplevel_box;
	HeaderBar header_bar;
		Button open_menu;
			Menu menu_top;
				Menu fontsize_submenu; // "canvas fontsize" submenu of menu_top
				Menu marginsize_submenu; // "margin size" submenu of menu_top
				Menu color_submenu; // "1D histogram color" submenu of menu_top
				Menu palette_submenu; // "2D histogram palette" submenu of menu_top
				version(gtk3) { Popover menu_popover; }
				version(gtk4) { PopoverMenu menu_popover; }
		Button open_soundscope;
		Button open_elderpt;
		Button open_elder;
		Label  header_title;
	Paned workspace;
		Box item_view_box; // holds item_view's filter bar above item_view_scrolled_window
			ScrolledWindow filter_bar_scrolled_window; // lets the filter bar scroll sideways instead of forcing workspace's left pane to stay wide, see the constructor
			ScrolledWindow item_view_scrolled_window;
				ItemView item_view;
		PlotWidget plot_widget;

	SimpleAction window_fontsize_10;
	SimpleAction window_fontsize_15;
	SimpleAction window_fontsize_20;
	SimpleAction window_fontsize_25;
	SimpleAction window_fontsize_30;

	SimpleAction window_marginx_0;
	SimpleAction window_marginx_10;
	SimpleAction window_marginx_20;
	SimpleAction window_marginx_50;
	SimpleAction window_marginx_100;
	SimpleAction window_marginy_0;
	SimpleAction window_marginy_10;
	SimpleAction window_marginy_20;
	SimpleAction window_marginy_50;
	SimpleAction window_marginy_100;

	SimpleAction window_color_blue;
	SimpleAction window_color_red;
	SimpleAction window_color_green;
	SimpleAction window_color_purple;
	SimpleAction window_color_yellow;
	SimpleAction window_color_black;
	SimpleAction window_color_teal;

	SimpleAction window_palette_viridis;
	SimpleAction window_palette_grayscale;
	SimpleAction window_palette_bluish;
	SimpleAction window_palette_rainbow;
	SimpleAction window_palette_hot;

	SimpleAction new_window;
	SimpleAction save_session;
	SimpleAction save_session_as;
	SimpleAction open_session;
	SimpleAction open_filehistogram;
	SimpleAction open_filemfile;
	SimpleAction open_filexydata;
	SimpleAction open_import_histogram;
	SimpleAction open_import_xydata;
	SimpleAction show_keyboard_shortcuts;
	SimpleAction show_about_window;
	SimpleAction quit_program;
	SimpleAction expand_all_selected;
	SimpleAction hist2d_projection_y;
	SimpleAction hist2d_projection_x;
	SimpleAction remove_all_selected;
	SimpleAction show_all_selected;
	SimpleAction show_all_recursive;
	SimpleAction hide_all_selected;
	SimpleAction hide_all_recursive;
	SimpleAction reset_all_selected;
	SimpleAction reset_all_recursive;

	import gtk.EventControllerKey;
	EventControllerKey event_controller_key;

	import glib.Timeout;
	Timeout open_session_timeout;

public:

	void update_from_canvas() {
		assert(item_view !is null);
		item_view.sync_with_session();
		item_view.sync_with_canvas(canvas);
		// reveal items that just got shown programmatically (e.g. "show in new window", or a
		// 2d-projection window's auto-generated "show" command) -- this only runs when
		// canvas.itemnames actually changed (see ui.update_window_gui()'s canvas_items_changed
		// flag), so a plain user checkbox click (which goes through the lighter-weight
		// update_window=false path) is unaffected, same as for expand_all_shown_items()'s
		// original call at window-construction time below.
		item_view.expand_all_shown_items(canvas);
		plot_widget.sync_with_canvas(canvas);
	}

	// Shows one dialog listing every message in errors (one per line), or does nothing if there
	// are none. Used by the file-picker handlers below so that e.g. a name collision on one of
	// several selected files (session_save's "item already exists" exception) is reported
	// without aborting the rest of the batch or letting the exception escape into GTK's C
	// callback dispatch, where it previously crashed the app instead of being caught.
	void show_errors(string[] errors) {
		if (errors.length == 0) return;
		import gtk.MessageDialog, std.array;
		auto error_dialog = new MessageDialog(this,
			              GtkDialogFlags.DESTROY_WITH_PARENT,
			              GtkMessageType.OTHER, // not ERROR/WARNING: avoids the sound-theme hook, see failed_item_names handling in drawFunc
			              GtkButtonsType.NONE,
			              errors.join("\n"));
		error_dialog.show();
	}

	this(string window_name, CanvasProperties *canvas_properties, Application application) {
		canvas = canvas_properties;
		super(application);
		setDecorated(true);
		// check arguments
		import std.algorithm;
		width  = (canvas_properties.width >0)?max(canvas_properties.width , min_width):min_width;
		height = (canvas_properties.height>0)?max(canvas_properties.height, min_height):min_height;
		version(gtk3) {
			move(canvas.xpos, canvas.ypos);
		}

		//cursor_normal = new Cursor(CursorType.ARROW);
		//cursor_window_resize_top_left = new Cursor(CursorType.TOP_LEFT_CORNER);


		import ui;

		window_fontsize_10 = new SimpleAction("window_fontsize_10", null);
		window_fontsize_10.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winfontsize(window_name, 10);
		});
		addAction(window_fontsize_10);
		window_fontsize_15 = new SimpleAction("window_fontsize_15", null);
		window_fontsize_15.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winfontsize(window_name, 15);
		});
		addAction(window_fontsize_15);
		window_fontsize_20 = new SimpleAction("window_fontsize_20", null);
		window_fontsize_20.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winfontsize(window_name, 20);
		});
		addAction(window_fontsize_20);
		window_fontsize_25 = new SimpleAction("window_fontsize_25", null);
		window_fontsize_25.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winfontsize(window_name, 25);
		});
		addAction(window_fontsize_25);
		window_fontsize_30 = new SimpleAction("window_fontsize_30", null);
		window_fontsize_30.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winfontsize(window_name, 30);
		});
		addAction(window_fontsize_30);

		window_marginx_0 = new SimpleAction("window_marginx_0", null);
		window_marginx_0.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginx(window_name, 0);
		});
		addAction(window_marginx_0);
		window_marginx_10 = new SimpleAction("window_marginx_10", null);
		window_marginx_10.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginx(window_name, 10);
		});
		addAction(window_marginx_10);
		window_marginx_20 = new SimpleAction("window_marginx_20", null);
		window_marginx_20.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginx(window_name, 20);
		});
		addAction(window_marginx_20);
		window_marginx_50 = new SimpleAction("window_marginx_50", null);
		window_marginx_50.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginx(window_name, 50);
		});
		addAction(window_marginx_50);
		window_marginx_100 = new SimpleAction("window_marginx_100", null);
		window_marginx_100.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginx(window_name, 100);
		});
		addAction(window_marginx_100);

		window_marginy_0 = new SimpleAction("window_marginy_0", null);
		window_marginy_0.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginy(window_name, 0);
		});
		addAction(window_marginy_0);
		window_marginy_10 = new SimpleAction("window_marginy_10", null);
		window_marginy_10.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginy(window_name, 10);
		});
		addAction(window_marginy_10);
		window_marginy_20 = new SimpleAction("window_marginy_20", null);
		window_marginy_20.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginy(window_name, 20);
		});
		addAction(window_marginy_20);
		window_marginy_50 = new SimpleAction("window_marginy_50", null);
		window_marginy_50.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginy(window_name, 50);
		});
		addAction(window_marginy_50);
		window_marginy_100 = new SimpleAction("window_marginy_100", null);
		window_marginy_100.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winmarginy(window_name, 100);
		});
		addAction(window_marginy_100);

		window_color_blue = new SimpleAction("window_color_blue", null);
		window_color_blue.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "blue");
		});
		addAction(window_color_blue);
		window_color_red = new SimpleAction("window_color_red", null);
		window_color_red.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "red");
		});
		addAction(window_color_red);
		window_color_green = new SimpleAction("window_color_green", null);
		window_color_green.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "green");
		});
		addAction(window_color_green);
		window_color_purple = new SimpleAction("window_color_purple", null);
		window_color_purple.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "purple");
		});
		addAction(window_color_purple);
		window_color_yellow = new SimpleAction("window_color_yellow", null);
		window_color_yellow.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "yellow");
		});
		addAction(window_color_yellow);
		window_color_black = new SimpleAction("window_color_black", null);
		window_color_black.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "black");
		});
		addAction(window_color_black);
		window_color_teal = new SimpleAction("window_color_teal", null);
		window_color_teal.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.wincolor(window_name, "teal");
		});
		addAction(window_color_teal);

		window_palette_viridis = new SimpleAction("window_palette_viridis", null);
		window_palette_viridis.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winpalette(window_name, "viridis");
		});
		addAction(window_palette_viridis);
		window_palette_grayscale = new SimpleAction("window_palette_grayscale", null);
		window_palette_grayscale.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winpalette(window_name, "grayscale");
		});
		addAction(window_palette_grayscale);
		window_palette_bluish = new SimpleAction("window_palette_bluish", null);
		window_palette_bluish.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winpalette(window_name, "bluish");
		});
		addAction(window_palette_bluish);
		window_palette_rainbow = new SimpleAction("window_palette_rainbow", null);
		window_palette_rainbow.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winpalette(window_name, "rainbow");
		});
		addAction(window_palette_rainbow);
		window_palette_hot = new SimpleAction("window_palette_hot", null);
		window_palette_hot.addOnActivate(delegate(Variant var, SimpleAction action) {
			ui.winpalette(window_name, "hot");
		});
		addAction(window_palette_hot);

		new_window = new SimpleAction("new_window", null);
		new_window.addOnActivate(delegate(Variant var, SimpleAction action) {
			for (int i = 0; i < 100;++i) {
				import std.conv;
				try {
					ui.win("window" ~ i.to!string);
					break;
				} catch(Exception e) {
					// window with this name was probably already present
				}
			}
		});
		addAction(new_window);

		save_session = new SimpleAction("save_session", null);
		save_session.addOnActivate(delegate(Variant var, SimpleAction action) {
			import fairy;
			fairy.session.write_to_file();
		});
		addAction(save_session);

		save_session_as = new SimpleAction("save_session_as", null);
		save_session_as.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog, gtk.FileFilter; 
			auto dialog = new FileChooserDialog("choose session name", /*parent_window=*/this, FileChooserAction.SAVE);
				auto session_filter = new FileFilter; 
				     session_filter.addPattern("*.session"); 
				     session_filter.setName("*.session");
				dialog.addFilter(session_filter);
				dialog.setCreateFolders(true);
				dialog.addOnResponse((int response, Dialog dialog) {
					if (response == ResponseType.OK) {
						import std.algorithm, std.path, std.file, std.string, std.stdio;
						auto cwd = getcwd().fixWindowsPaths;
						version(gtk3) {
							auto filename = (cast(FileChooserDialog)dialog).getFilenames().toArray!string[0].fixWindowsPaths().chompPrefix(cwd~"/");
						}
						version(gtk4) {
							auto filename = (cast(FileChooserDialog)dialog).getFile().getPath().fixWindowsPaths().chompPrefix(cwd~"/");
							//import std.stdio; writeln("filename=", filename);
						}
						if (filename.endsWith(".session")) { filename = filename[0..$-8]; }
						import ui;
						import fairy;
						session_save(filename);
						//foreach(ref window; GtkGui.main_windows) window.header_bar.setTitle("fairy - " ~ fairy.session.name ~ " - " ~ window_name);
						//runningSession.rename(filename); 
						//runningSession.writeToFile();
						//notifySessionChange();
						dialog.close();
					} 
					if (response == ResponseType.CANCEL) { dialog.close(); }
				});
			dialog.show();
		});
		addAction(save_session_as);

		open_session = new SimpleAction("open_session", null);
		open_session.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog, gtk.FileFilter; 
			auto dialog = new FileChooserDialog("choose session file", /*parent_window=*/this, FileChooserAction.OPEN 
												// following is only needed when labels and actions are needed
				                               //,["Open",              "Cancel"           ] 
				                               //,[ResponseType.ACCEPT, ResponseType.CANCEL]
				                               );
				auto session_filter = new FileFilter; 
				     session_filter.addPattern("*.session"); 
				     session_filter.setName("*.session");
				dialog.addFilter(session_filter);
				dialog.addOnResponse((int response, Dialog dialog) {
					if (response == ResponseType.OK) {
						import std.algorithm, std.path, std.file, std.string, std.stdio;
						auto cwd = getcwd().fixWindowsPaths;
						version(gtk3) {
							auto filename = (cast(FileChooserDialog)dialog).getFilenames().toArray!string[0].fixWindowsPaths().chompPrefix(cwd~"/");
						}
						version(gtk4) {
							auto filename = (cast(FileChooserDialog)dialog).getFile().getPath().fixWindowsPaths().chompPrefix(cwd~"/");
							//import std.stdio; writeln("filename=", filename);
						}
						if (filename.endsWith(".session")) { filename = filename[0..$-8]; }
						// execute the command with a short delay to make sure the dialog window is closed before the action is executed
						open_session_timeout = new Timeout(100, delegate bool() {
							//import ui;
							//ui.session_open(filename);
							import fairy, cmdline;
							fairy.console_tid.send(Command("session_close"));
							fairy.console_tid.send(Command("session_open " ~ filename));
							return false;
						});
						dialog.close();
					} 
					if (response == ResponseType.CANCEL) dialog.close(); 
				});
			dialog.show();

		});
		addAction(open_session);

		open_filehistogram = new SimpleAction("open_filehistogram", null);
		open_filehistogram.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog;
			auto dialog = new FileChooserDialog("choose histogram file(s)", /*parent_window=*/this, FileChooserAction.OPEN);
			dialog.setSelectMultiple(true);
			dialog.addOnResponse((int response, Dialog dialog) {
				if (response == ResponseType.OK) {
					version(gtk3) {
						auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string;
					}
					version(gtk4) {
						// multi-select would need a gio.File class binding that isn't available here
						auto filenames = [(cast(FileChooserDialog)dialog).getFile().getPath()];
					}
					import ui;
					string[] errors;
					foreach(filename; filenames) {
						try {
							ui.filehistogram(filename.relative_to_cwd_if_local());
						} catch (Exception e) {
							errors ~= filename ~ ": " ~ e.msg;
						}
					}
					show_errors(errors);
				}
				dialog.close();
			});
			dialog.show();
		});
		addAction(open_filehistogram);

		open_filemfile = new SimpleAction("open_filemfile", null);
		open_filemfile.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog;
			auto dialog = new FileChooserDialog("choose mfile LC matrix file(s)", /*parent_window=*/this, FileChooserAction.OPEN);
			dialog.setSelectMultiple(true);
			dialog.addOnResponse((int response, Dialog dialog) {
				if (response == ResponseType.OK) {
					version(gtk3) {
						auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string;
					}
					version(gtk4) {
						// multi-select would need a gio.File class binding that isn't available here
						auto filenames = [(cast(FileChooserDialog)dialog).getFile().getPath()];
					}
					import ui;
					string[] errors;
					foreach(filename; filenames) {
						try {
							ui.filemfile(filename.relative_to_cwd_if_local());
						} catch (Exception e) {
							errors ~= filename ~ ": " ~ e.msg;
						}
					}
					show_errors(errors);
				}
				dialog.close();
			});
			dialog.show();
		});
		addAction(open_filemfile);

		open_filexydata = new SimpleAction("open_filexydata", null);
		open_filexydata.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog, gtk.FileFilter;
			auto dialog = new FileChooserDialog("choose CSV x,y[,error] file(s)", /*parent_window=*/this, FileChooserAction.OPEN);
			auto csv_filter = new FileFilter;
			     csv_filter.addPattern("*.csv");
			     csv_filter.setName("*.csv");
			dialog.addFilter(csv_filter);
			auto all_filter = new FileFilter;
			     all_filter.addPattern("*");
			     all_filter.setName("all files");
			dialog.addFilter(all_filter);
			dialog.setSelectMultiple(true);
			dialog.addOnResponse((int response, Dialog dialog) {
				if (response == ResponseType.OK) {
					version(gtk3) {
						auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string;
					}
					version(gtk4) {
						// multi-select would need a gio.File class binding that isn't available here
						auto filenames = [(cast(FileChooserDialog)dialog).getFile().getPath()];
					}
					import ui;
					string[] errors;
					foreach(filename; filenames) {
						try {
							ui.filexydata(filename.relative_to_cwd_if_local());
						} catch (Exception e) {
							errors ~= filename ~ ": " ~ e.msg;
						}
					}
					show_errors(errors);
				}
				dialog.close();
			});
			dialog.show();
		});
		addAction(open_filexydata);

		open_import_histogram = new SimpleAction("open_import_histogram", null);
		open_import_histogram.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog;
			auto dialog = new FileChooserDialog("choose histogram file(s) to import", /*parent_window=*/this, FileChooserAction.OPEN);
			dialog.setSelectMultiple(true);
			dialog.addOnResponse((int response, Dialog dialog) {
				if (response == ResponseType.OK) {
					version(gtk3) {
						auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string;
					}
					version(gtk4) {
						// multi-select would need a gio.File class binding that isn't available here
						auto filenames = [(cast(FileChooserDialog)dialog).getFile().getPath()];
					}
					import ui;
					string[] errors;
					foreach(filename; filenames) {
						try {
							ui.import_histogram(filename.relative_to_cwd_if_local());
						} catch (Exception e) {
							errors ~= filename ~ ": " ~ e.msg;
						}
					}
					show_errors(errors);
				}
				dialog.close();
			});
			dialog.show();
		});
		addAction(open_import_histogram);

		open_import_xydata = new SimpleAction("open_import_xydata", null);
		open_import_xydata.addOnActivate(delegate(Variant var, SimpleAction action) {
			import gtk.FileChooserDialog, gtk.Dialog, gtk.FileFilter;
			auto dialog = new FileChooserDialog("choose CSV x,y[,error] file(s) to import", /*parent_window=*/this, FileChooserAction.OPEN);
			auto csv_filter = new FileFilter;
			     csv_filter.addPattern("*.csv");
			     csv_filter.setName("*.csv");
			dialog.addFilter(csv_filter);
			auto all_filter = new FileFilter;
			     all_filter.addPattern("*");
			     all_filter.setName("all files");
			dialog.addFilter(all_filter);
			dialog.setSelectMultiple(true);
			dialog.addOnResponse((int response, Dialog dialog) {
				if (response == ResponseType.OK) {
					version(gtk3) {
						auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string;
					}
					version(gtk4) {
						// multi-select would need a gio.File class binding that isn't available here
						auto filenames = [(cast(FileChooserDialog)dialog).getFile().getPath()];
					}
					import ui;
					string[] errors;
					foreach(filename; filenames) {
						try {
							ui.import_xydata(filename.relative_to_cwd_if_local());
						} catch (Exception e) {
							errors ~= filename ~ ": " ~ e.msg;
						}
					}
					show_errors(errors);
				}
				dialog.close();
			});
			dialog.show();
		});
		addAction(open_import_xydata);

		quit_program = new SimpleAction("quit", null);
		quit_program.addOnActivate(delegate(Variant var, SimpleAction action) {
			import ui;
			ui.quit();
		});
		addAction(quit_program);

		expand_all_selected = new SimpleAction("expand_all", null);
		expand_all_selected.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.expand_all_selected();
		});
		addAction(expand_all_selected);

		hist2d_projection_y = new SimpleAction("hist2d_projection_y", null);
		hist2d_projection_y.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.hist2d_projection_xy('y');
		});
		addAction(hist2d_projection_y);

		hist2d_projection_x = new SimpleAction("hist2d_projection_x", null);
		hist2d_projection_x.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.hist2d_projection_xy('x');
		});
		addAction(hist2d_projection_x);

		show_all_selected = new SimpleAction("show_all_selected", null);
		show_all_selected.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.show_all_selected();
		});
		addAction(show_all_selected);

		show_all_recursive = new SimpleAction("show_all_recursive", null);
		show_all_recursive.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.show_all_recursive();
		});
		addAction(show_all_recursive);

		hide_all_selected = new SimpleAction("hide_all_selected", null);
		hide_all_selected.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.hide_all_selected();
		});
		addAction(hide_all_selected);

		hide_all_recursive = new SimpleAction("hide_all_recursive", null);
		hide_all_recursive.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.hide_all_recursive();
		});
		addAction(hide_all_recursive);

		reset_all_selected = new SimpleAction("reset_all_selected", null);
		reset_all_selected.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.reset_all_selected();
		});
		addAction(reset_all_selected);

		reset_all_recursive = new SimpleAction("reset_all_recursive", null);
		reset_all_recursive.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.reset_all_recursive();
		});
		addAction(reset_all_recursive);

		remove_all_selected = new SimpleAction("remove_selected", null);
		remove_all_selected.addOnActivate(delegate(Variant var, SimpleAction action) {
			item_view.remove_all_selected();
		});
		addAction(remove_all_selected);


		name = window_name;

		//import app;
		setTitle("fairy - " ~ window_name);

		// set window size
		import gdk.Display;
		import std.algorithm;
		setDefaultSize(canvas_properties.width, canvas_properties.height);

		header_bar = new HeaderBar;
		// add title to header bar
		import fairy;
		header_title = new Label("fairy - " ~ fairy.session.name ~ " - " ~ window_name);
		version(gtk4) { 
			header_bar.setTitleWidget(header_title); 
			//header_bar.setShowTitleButtons(false); // to match gtk3 behavior
		}
		version(gtk3) { 
			header_bar.setTitle("fairy - " ~ fairy.session.name ~ " - " ~ window_name); 
		}

		// add menu and other buttons to title bar
		open_menu      = new Button();
		version(gtk3) {
			import gtk.Image, gtk.c.types;
			auto open_image = new Image;
			open_image.setFromIconName("open-menu-symbolic", IconSize.LARGE_TOOLBAR);
			open_menu.setImage(open_image);
			header_bar.setShowCloseButton(true);
			header_bar.setDecorationLayout("menu:minimize,maximize,close");
		}
		version(gtk4) { 
			open_menu.setIconName("open-menu-symbolic"); 
			header_bar.setShowTitleButtons(true);
		}





		header_bar.packStart(open_menu);

		version(elderpt) {
			open_elderpt = new Button("Elderpt");
			open_elderpt.addOnClicked((Button button) { new SingleWindow!ElderPtWindow(application); } );
			header_bar.packStart(open_elderpt);
		}
		version(elder) {
			open_elder = new Button("Elder");
			open_elder.addOnClicked((Button button) { new SingleWindow!ElderWindow(application); } );
			header_bar.packStart(open_elder);
		}

		show_keyboard_shortcuts = new SimpleAction("show_keyboard_shortcuts", null);
		show_keyboard_shortcuts.addOnActivate(delegate(Variant var, SimpleAction action) {
									new SingleWindow!KeyboardShortcutWindow(application); 
								});
		addAction(show_keyboard_shortcuts);
		
		show_about_window = new SimpleAction("show_about_window", null);
		show_about_window.addOnActivate(delegate(Variant var, SimpleAction action) {
									new SingleWindow!AboutWindow(application); 
								});
		addAction(show_about_window);

		application.setAccelsForAction("win.new_window", ["<Control>n"]);
		application.setAccelsForAction("win.open_session", ["<Control>o"]);

		fontsize_submenu = new Menu;
		fontsize_submenu.append("10", "win.window_fontsize_10");
		fontsize_submenu.append("15", "win.window_fontsize_15");
		fontsize_submenu.append("20", "win.window_fontsize_20");
		fontsize_submenu.append("25", "win.window_fontsize_25");
		fontsize_submenu.append("30", "win.window_fontsize_30");

		marginsize_submenu = new Menu;
		marginsize_submenu.append("x: 0%",   "win.window_marginx_0");
		marginsize_submenu.append("x: 10%",  "win.window_marginx_10");
		marginsize_submenu.append("x: 20%",  "win.window_marginx_20");
		marginsize_submenu.append("x: 50%",  "win.window_marginx_50");
		marginsize_submenu.append("x: 100%", "win.window_marginx_100");
		marginsize_submenu.append("y: 0%",   "win.window_marginy_0");
		marginsize_submenu.append("y: 10%",  "win.window_marginy_10");
		marginsize_submenu.append("y: 20%",  "win.window_marginy_20");
		marginsize_submenu.append("y: 50%",  "win.window_marginy_50");
		marginsize_submenu.append("y: 100%", "win.window_marginy_100");

		color_submenu = new Menu;
		color_submenu.append("teal",   "win.window_color_teal");
		color_submenu.append("blue",   "win.window_color_blue");
		color_submenu.append("red",    "win.window_color_red");
		color_submenu.append("green",  "win.window_color_green");
		color_submenu.append("purple", "win.window_color_purple");
		color_submenu.append("yellow", "win.window_color_yellow");
		color_submenu.append("black",  "win.window_color_black");

		palette_submenu = new Menu;
		palette_submenu.append("viridis",   "win.window_palette_viridis");
		palette_submenu.append("grayscale", "win.window_palette_grayscale");
		palette_submenu.append("bluish",    "win.window_palette_bluish");
		palette_submenu.append("rainbow",   "win.window_palette_rainbow");
		palette_submenu.append("hot",       "win.window_palette_hot");

		menu_top = new Menu;
		menu_top.append("new window",         "win.new_window");
		menu_top.append("save session",       "win.save_session");
		menu_top.append("save session as",    "win.save_session_as");
		menu_top.append("open session",       "win.open_session");
		menu_top.append("open histogram file", "win.open_filehistogram");
		menu_top.append("open mfile LC histogram", "win.open_filemfile");
		menu_top.append("open CSV data file",  "win.open_filexydata");
		menu_top.append("import histogram",    "win.open_import_histogram");
		menu_top.append("import xydata",       "win.open_import_xydata");
		menu_top.appendSubmenu("canvas fontsize", fontsize_submenu);
		menu_top.appendSubmenu("margin size",     marginsize_submenu);
		menu_top.appendSubmenu("1D histogram color",   color_submenu);
		menu_top.appendSubmenu("2D histogram palette", palette_submenu);
		menu_top.append("keyboard shortcuts", "win.show_keyboard_shortcuts");
		menu_top.append("about fairy",        "win.show_about_window");
		menu_top.append("quit",               "win.quit");
		version(gtk3) {
			menu_popover = new Popover(open_menu);
			menu_popover.bindModel(menu_top, null);
			//menu_popover.setHasArrow(false); // how to remove the arrow?
		}
		version(gtk4) {
			menu_popover = new PopoverMenu(menu_top);
			menu_popover.setParent(open_menu);
			//menu_popover.setHasArrow(false);
		}
		menu_popover.setPosition(PositionType.BOTTOM);
		open_menu.addOnClicked((Button button) => menu_popover.setVisible(true));


		//open_soundscope = new Button("soundscope");
		//open_soundscope.addOnClicked(delegate(Button button) {
		//	import soundscope;
		//	new SoundScopeWindow(application);
		//});
		//header_bar.packStart(open_soundscope);


		window_toplevel_box = new Box(GtkOrientation.VERTICAL,0);


		plot_widget = new PlotWidget(canvas_properties, window_name);//(area, window_name);
		plot_widget.setHexpand(true);

		item_view = new ItemView(plot_widget, this);

		item_view.sync_with_session();
		item_view.sync_with_canvas(canvas);
		item_view.expand_all_shown_items(canvas);

		item_view_scrolled_window = new ScrolledWindow();
		item_view_scrolled_window.setPropagateNaturalWidth(true);
		item_view_scrolled_window.setPropagateNaturalHeight(true);
		item_view_scrolled_window.setChild(item_view);

		// The filter bar's entry + 3 checkboxes have a real combined minimum width (so that
		// their labels stay readable), and a plain Box reports that minimum straight up through
		// to workspace -- unlike item_view_scrolled_window, whose own minimum is tiny since
		// GtkScrolledWindow handles arbitrarily narrow allocations via its own scrollbars. Without
		// this, workspace's left pane could no longer be dragged narrower than the filter bar's
		// minimum width, silently clipping item names with no way to scroll back to them. Wrapping
		// the filter bar in its own horizontally-scrolling ScrolledWindow (same idea as
		// PlotWidget's controls_scrolled_window below, for the same reason) fixes this: the pane
		// can shrink arbitrarily narrow again, and the filter bar itself just grows a horizontal
		// scrollbar if squeezed tighter than its own content needs.
		filter_bar_scrolled_window = new ScrolledWindow();
		import gtk.c.types : PolicyType;
		filter_bar_scrolled_window.setPolicy(PolicyType.AUTOMATIC, PolicyType.NEVER);
		filter_bar_scrolled_window.setPropagateNaturalHeight(true); // stay only as tall as the filter bar itself needs
		filter_bar_scrolled_window.setChild(item_view.filter_bar);

		item_view_box = new Box(GtkOrientation.VERTICAL, 0);
		item_view_box.append(item_view_scrolled_window);
		item_view_box.append(filter_bar_scrolled_window);

		workspace = new Paned(GtkOrientation.HORIZONTAL);
		workspace.setPosition(canvas_properties.gui_paned_value);
		version (gtk3) {
			workspace.add(item_view_box, plot_widget);
			//add(workspace);
		}
		version(gtk4) {
			workspace.setStartChild(item_view_box);
			workspace.setResizeStartChild(false);
			workspace.setShrinkStartChild(true);
			workspace.setEndChild(plot_widget);
			workspace.setResizeEndChild(true);
			workspace.setShrinkEndChild(false);
		}
		version(gtk3) {
			addOnHide((Widget) {
				import fairy;
				try {
					if ((name in GtkGui.main_windows) !is null) GtkGui.main_windows.remove(name);
					fairy.session.close_window(name);
				} catch (Exception e) {
					// nothing
					// we land here if the close was executed from command line 
					// then fairy.sesssion.close_window is executed once called from command line
					// and again if the window gets a Destroy-notification
				}
			});
		}
		version(gtk4) {
			setHideOnClose(true);
			addOnHide((Widget) {
				import fairy;
				try {
					if ((name in GtkGui.main_windows) !is null) GtkGui.main_windows.remove(name);
					fairy.session.close_window(name);
				} catch (Exception e) {
					// nothing
					// we land here if the close was executed from command line 
					// then fairy.sesssion.close_window is executed once called from command line
					// and again if the window gets a Hide-notification
				}
			});
		}
		addOnRealize((Widget) {
			version (gtk3) {
				import std.stdio;
				getDefaultSize(width,height);
			} 
			version(gtk4) {
				import std.stdio;
				bool mdrawFuncaximized = isMaximized();
				getDefaultSize(width,height);
				import gdk.Display, gdk.MonitorGdk;
				auto monitors = Display.getDefault().getMonitors();
				//writeln("monitors size=", monitors.getNItems());
				auto monitor = new MonitorGdk( cast(GdkMonitor*)monitors.getItem(0) );
				GdkRectangle rect;
				monitor.getGeometry(rect);
				//writeln("rect ", rect);
			}		
		});

		version(gtk3) {
			// GTK3's "key-press-event" is RUN_LAST: handlers connected the normal way (the
			// default, used here previously) run *before* the window's own default handler,
			// which is what actually delivers the event to the focused widget first -- so an
			// unconditional `return true` here swallowed every keystroke before a focused widget
			// like filter_entry ever got a chance to see it, regardless of what had focus.
			// Connecting with ConnectFlags.AFTER instead makes this run *after* that default
			// delivery: if the focused widget already handled the key (e.g. an entry inserting a
			// character), emission stops there and this is never called; otherwise it proceeds
			// exactly as before. Must also disable item_view's built-in interactive search (type-
			// ahead find), which would otherwise start consuming letter keys once a row is
			// focused, now that this is no longer unconditionally first -- gtk4 avoids the same
			// problem differently, see the version(gtk4) block below. This alone is enough:
			// making item_view itself non-focusable (an earlier version of this fix) also broke
			// Ctrl/Shift multi-select by mouse, which depends on item_view being focusable.
			item_view.setEnableSearch(false);
			import gobject.c.types : ConnectFlags;
			addOnKeyPress(delegate bool(GdkEventKey* e, Widget w) { // the action to perform if that menu entry is selected
				handle_keyboard_shortcut(e.keyval, (e.state & GdkModifierType.CONTROL_MASK) != 0);
				return true; // don't propagate
				//return false; // propagate
			}, ConnectFlags.AFTER);
		}
		version(gtk4) {
			event_controller_key = new EventControllerKey();
			event_controller_key.addOnKeyPressed(delegate bool(uint keyval, uint keycode, GdkModifierType mod, EventControllerKey controller) {
				handle_keyboard_shortcut(keyval, (mod & GdkModifierType.CONTROL_MASK) != 0);
				return true; // don't propagate further				
			});
			this.addController(event_controller_key);
			
			item_view.setFocusable(false);  // prevent other widgets from stealing the key press events 
			plot_widget.setFocusable(false);// (see https://docs.gtk.org/gtk4/input-handling.html)

		}
		window_toplevel_box.append(workspace);

		this.setChild(window_toplevel_box);
		this.setTitlebar(header_bar);

		setSizeRequest(-1,-1);
		present();


		version(gtk3){ 
			showAll();
		}
	}

	void handle_keyboard_shortcut(uint keyval, bool ctrl_pressed) {
		import ui;
		switch(keyval) {
			case '1': .. case '9': plot_widget.spin_n_columns.setValue(keyval-'0'); break;
			case 'u': ui.winrefresh(name);                                 break;
			case 'p': ui.winfastpoll(name);                                break;
			case 'q': if (ctrl_pressed) ui.quit();
					  else              ui.winzoom(name,1*1.2);                              
			break;
			case 'e': ui.winzoom(name,1/1.1666666666);                     break;
			case 'a': ui.winmove(name,'x',-0.2);                           break;
			case 'd': ui.winmove(name,'x',+0.2);                           break;
			case 's': ui.winmove(name,'y',-0.2);                           break;
			case 'w': if (ctrl_pressed) ui.close(name);
			          else              ui.winmove(name,'y',+0.2);
			break;
			case 'n': if (ctrl_pressed) {
						for (int i = 0; i < 100;++i) {
							import std.conv;
							try {
								ui.win("window" ~ i.to!string);
								break;
							} catch(Exception e) {
								// window with this name was probably already present
							}
						}
			          }
			break;
			case 'o': ui.overlay(name);                                    break;
			case 'b': ui.colorbar(name);                                   break;
			case 'c': plot_widget.radio_colmajor.setActive(true);          break;
			case 'r': plot_widget.radio_rowmajor.setActive(true);          break;
			case 'z': ui.autoscale(name, 'z', "toggle");                   break;
			case 'x': ui.autoscale(name, 'x', "toggle");                   break;
			case 'y': ui.autoscale(name, 'y', "toggle");                   break;
			case 'l': ui.logscale (name, canvas.dim==2?'z':'y', "toggle"); break;
			case 'f': ui.winfit(name);                                     break;
			case 'm': ui.winautozoom(name, "toggle");                      break;
			case 't': ui.winshowstats(name, "toggle");                     break;
			case 'i': ui.windrawfilled(name, "toggle");                    break;
			case 'g':ui.grid(name,"x","toggle");ui.grid(name,"y","toggle");break;
			default: {}
		}
	}


}

import gtk.TreeStore, gtk.TreeView, gtk.TreeIter;

class ItemView : TreeView {

	// the view's model is filtermodel (see the constructor), so getSelectedIters() returns iters
	// relative to filtermodel; all the rest of this class works directly with treestore, so this
	// helper converts each selected iter back to its treestore (child) iter once, here, rather
	// than at every one of this method's many call sites.
	private TreeIter filterIterToChild(TreeIter filterIter) {
		TreeIter childIter;
		filtermodel.convertIterToChildIter(childIter, filterIter);
		return childIter;
	}

	// A stable identifier for a treestore row, independent of its position/index (which can shift
	// as items are added/removed elsewhere in the tree): the chain of COLUMN_NAME values from the
	// root down to this row, e.g. "LaBr/Calibrated". Used as the key for expanded_state.
	private string folder_key(TreeIter iter) {
		import std.algorithm, std.array, std.range;
		string[] parts;
		TreeIter cur = iter;
		for (;;) {
			parts ~= treestore.getString(cur, COLUMN_NAME);
			TreeIter parent = null;
			if (!treestore.iterParent(parent, cur)) break;
			cur = parent;
		}
		return parts.retro.join("/");
	}

	version(gtk3) { // override gtkd-3's TreeView.getSelectedIters() convenience function to add the filter->child conversion
		override TreeIter[] getSelectedIters() {
			import gtk.TreePath;
			TreeIter[] iters;
			auto selection = getSelection();
			TreeModelIF model = getModel();
			TreeIter iter = new TreeIter();
			foreach ( TreePath p; selection.getSelectedRows(model) ) {
				if ( model.getIter(iter,p) ) {
					iters ~= filterIterToChild(iter);
					iter = new TreeIter();
				}
			}
			return iters;
		}
	}
	version(gtk4) { // GtkD-3 has this as convenience function (not a genuine gtk function) that is missing in GtkD-4
		TreeIter[] getSelectedIters() {
			import gtk.TreePath;
			TreeIter[] iters;
			auto selection = getSelection();
			TreeModelIF model = getModel();
			auto paths = selection.getSelectedRows(model).toArray!TreePath;
			TreeIter iter;
			foreach ( TreePath p; paths ) {
				if ( model.getIter(iter,p) ) {
					iters ~= filterIterToChild(iter);
				}
			}
			return iters;
		}
	}

	PlotWidget plotwidget;
	MainWindow main_window;

	enum {
		COLUMN_NAME,
		COLUMN_FULLNAME,
		COLUMN_IS_ITEM,         // if this is true, there is an item under that fullname, otherwise it is just a folder
		COLUMN_VISUALIZED,      // the checkbox to visualize the item (or recursively all items in the folder)
		COLUMN_FILTER_VISIBLE,  // whether this row currently passes the name/regex/shown filter (see recompute_filter_visibility); drives filtermodel.
		                        // must be GType.BOOLEAN (not .INT like COLUMN_VISUALIZED above): unlike a cell renderer's "active"
		                        // attribute binding, which GTK coerces automatically, TreeModelFilter.setVisibleColumn() reads this
		                        // column with g_value_get_boolean() directly and asserts if it isn't actually G_TYPE_BOOLEAN.
	}

	TreeStore treestore;
	import gtk.TreeModelFilter;
	TreeModelFilter filtermodel; // wraps treestore using COLUMN_FILTER_VISIBLE; this is the model actually shown in the view

	// item name filter bar: a text entry plus 4 checkboxes ("filter", "regex", "shown", "case sensitive"), see recompute_filter_visibility()
	import gtk.Entry, gtk.CheckButton, gtk.Box;
	Box filter_bar;
	Entry filter_entry;
	CheckButton filter_check;
	CheckButton regex_check;
	CheckButton shown_check;
	CheckButton case_sensitive_check; // unchecked (the default) means filtering is case-insensitive

	// Remembers which folders the user has expanded/collapsed, independent of the current filter.
	// filtermodel.refilter() (see recompute_filter_visibility()) does not preserve a row's
	// expanded state across it being filtered out and later shown again -- GTK treats a row
	// reappearing in the filter as new, so it resets to collapsed. Kept up to date live via
	// addOnRowExpanded()/addOnRowCollapsed() below (which fire for both user clicks and
	// programmatic expandRow() calls), and re-applied after every refilter() to whichever
	// remembered-expanded folders are still visible. Keyed by folder_key() (the chain of folder
	// names from the root, e.g. "LaBr/Calibrated") rather than by row index/path, since indices
	// can shift as items are added/removed but this doesn't.
	bool[string] expanded_state;


	version(gtk3) {
		import gtk.Menu, gtk.MenuItem;
		Menu popup_menu;

		Menu chi2_fitting_submenu;
		MenuItem chi2_fitting;  // submenu is attached to this item

		Menu loglh_fitting_submenu;
		MenuItem loglh_fitting; // submenu is attached to this item

		Menu create_marker_submenu;
		MenuItem create_marker;  // submenu is attached to this item

		Menu projection_submenu;
		MenuItem projection_menu;  // submenu is attached to this item

		Menu integrate_submenu;
		MenuItem integrate_menu;  // submenu is attached to this item

	}
	version(gtk4) {
		import gtk.PopoverMenu, gtk.Popover;
		import gio.Menu, gio.MenuItem;
		import gtk.GestureClick;
		GestureClick right_click;
		Menu menu;
		PopoverMenu popup_menu;
	}

	void expand_all_selected() {
		foreach(selected_iter; getSelectedIters()) {
			auto filter_path = filtermodel.convertChildPathToPath(treestore.getPath(selected_iter));
			if (filter_path !is null) this.expandRow(filter_path, true);
		}
	}
	void copy_selected_to_clipboard() {
		import std.array, std.algorithm;
		import gtk.Clipboard;
		import gdk.Display;
		string result = getSelectedIters().map!(iter => treestore.getString(iter, COLUMN_FULLNAME)).join(' ');
		Clipboard.getDefault(Display.getDefault()).setText(result, cast(int)result.length);
	}

	// opens a properties window (one per selected item) for all selected items that have one
	void open_properties_for_selected() {
		import fairy, std.algorithm;
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			if (fullname is null) continue;
			if (!session.items.byKey.canFind(fullname)) continue;
			new PropertiesWindow(main_window.getApplication(), session.items[fullname].item, fullname);
		}
	}

	// opens a "save as" dialog for the (single, see rebuild_popup_menu()'s any_exportable gating)
	// selected item that is a Hist1Export or Hist2Export, then runs ui.hist1export()/hist2export()
	// on the chosen filename.
	void export_selected() {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			if (fullname is null) continue;
			import fairy, histogram;
			auto item_ptr = fullname in session.items;
			if (item_ptr is null) continue;
			auto h1 = cast(Hist1Export)item_ptr.item;
			auto h2 = cast(Hist2Export)item_ptr.item;
			if (h1 is null && h2 is null) continue;

			import gtk.FileChooserDialog, gtk.Dialog;
			auto dialog = new FileChooserDialog("export " ~ fullname, /*parent_window=*/main_window, FileChooserAction.SAVE);
			dialog.setCreateFolders(true);
			import std.algorithm, std.array;
			dialog.setCurrentName(fullname.split('/').back ~ ".dat");
			dialog.addOnResponse((int response, Dialog dialog) {
				if (response == ResponseType.OK) {
					version(gtk3) {
						auto filename = (cast(FileChooserDialog)dialog).getFilenames().toArray!string[0];
					}
					version(gtk4) {
						auto filename = (cast(FileChooserDialog)dialog).getFile().getPath();
					}
					import ui;
					try {
						if (h1 !is null) ui.hist1export(fullname, filename.relative_to_cwd_if_local());
						else             ui.hist2export(fullname, filename.relative_to_cwd_if_local());
					} catch (Exception e) {
						main_window.show_errors([fullname ~ ": " ~ e.msg]);
					}
				}
				dialog.close();
			});
			dialog.show();
			break;
		}
	}

	void create_fitter_cauchy(bool dragupdate = true, bool loglikelihood = false) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					import std.stdio;
					string fitname;
					for (int i = 0;;++i) {
						fitname = (loglikelihood?"_logLfit_":"_chi2fit_");
						fitname ~= i.to!string;
						import fairy;
						if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
						if (i > 10) {
							writeln("something went wrong finding a fitter name");
							return;
						}
					}
					writeln("found selected fit data source: ", fullname);
					auto gatename = fullname ~ fitname ~ "/gate";
					auto funcname = fullname ~ fitname ~ "/function";
					auto left  = main_window.canvas.transform[0].min; 
					auto right = main_window.canvas.transform[0].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					auto bottom  = main_window.canvas.transform[1].min; 
					auto top     = main_window.canvas.transform[1].max;
					if (main_window.canvas.transform[1].logscale) {
						import std.math;
						top    = exp(top);
						bottom = exp(bottom);
					}
					double A = (top-bottom)/2;
					double s = (right-left)/8;
					double a = bottom+A/4;
					double b = 0;
					double x0 = 0.5*(left+right);
					string function_definition = "A*cauchy(x-x0,s)/cauchy(s,s)+a+b*(x-x0) ";
					string parameter_definition = "[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ";
					string handle_definition = "[x0,a]([s,A])";
					string result_definition = "[\"counts=A/cauchy(s,s)/binwidth\",\"area=A/cauchy(s,s)\",\"FWHM=s*2\",\"pos=x0\"]";
					string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~" "~ (loglikelihood?"true":"false");
					import cmdline;
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
						"funct "~funcname~" "~function_definition~" "~parameter_definition~" "~handle_definition~" "~ fullname~ " [\""~ gatename ~ "\"] " ~ result_definition ~  " " ~ dragupdate_and_loglikelihood ~ "\n" ~
						"show      "~gatename~" "~main_window.name ~ "\n" ~
						"show      "~funcname~" "~main_window.name;

					import std.stdio;
					writeln(command);
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit possible");
					cannot_project.show();
				}
			}
		}
	}



	void create_fitter_gauss(bool dragupdate = true, bool loglikelihood = false) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					import std.stdio;
					string fitname;
					for (int i = 0;;++i) {
						fitname = (loglikelihood?"_logLfit_":"_chi2fit_");
						fitname ~= i.to!string;
						import fairy;
						if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
						if (i > 10) {
							writeln("something went wrong finding a fitter name");
							return;
						}
					}
					writeln("found selected fit data source: ", fullname);
					auto gatename = fullname ~ fitname ~ "/gate";
					auto funcname = fullname ~ fitname ~ "/function";
					auto left  = main_window.canvas.transform[0].min; 
					auto right = main_window.canvas.transform[0].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					auto bottom  = main_window.canvas.transform[1].min; 
					auto top     = main_window.canvas.transform[1].max;
					if (main_window.canvas.transform[1].logscale) {
						import std.math;
						top    = exp(top);
						bottom = exp(bottom);
					}
					double A = (top-bottom)/2;
					double s = (right-left)/8;
					double a = bottom+A/4;
					double b = 0;
					double x0 = 0.5*(left+right);
					string function_definition = "A*gauss(x-x0,s)/gauss(s,s)+a+b*(x-x0) ";
					string parameter_definition = "[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ";
					string handle_definition = "[x0,a]([s,A])";
					string result_definition = "[\"counts=A/gauss(s,s)/binwidth\",\"area=A/gauss(s,s)\",\"sigma=s\",\"FWHM=s*2.35482\",\"pos=x0\"]";
					string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~" "~ (loglikelihood?"true":"false");
					import cmdline;
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
						"funct "~funcname~" "~function_definition~" "~parameter_definition~" "~handle_definition~" "~ fullname~ " [\""~ gatename ~ "\"] " ~ result_definition ~  " " ~ dragupdate_and_loglikelihood ~ "\n" ~
						"show      "~gatename~" "~main_window.name ~ "\n" ~
						"show      "~funcname~" "~main_window.name;

					import std.stdio;
					writeln(command);
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit possible");
					cannot_project.show();
				}
			}
		}
	}

	void create_fitter_two_gaussians(bool dragupdate = true, bool loglikelihood = false) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					import std.stdio;
					string fitname;
					for (int i = 0;;++i) {
						fitname = (loglikelihood?"_logLfit_":"_chi2fit_");
						fitname ~= i.to!string;
						import fairy;
						if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
					}
					writeln("found selected fit data source: ", fullname);
					auto gatename = fullname ~ fitname ~ "/gate";
					auto funcname = fullname ~ fitname ~ "/function";
					auto left  = main_window.canvas.transform[0].min; 
					auto right = main_window.canvas.transform[0].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					auto bottom  = main_window.canvas.transform[1].min; 
					auto top     = main_window.canvas.transform[1].max;
					if (main_window.canvas.transform[1].logscale) {
						import std.math;
						top    = exp(top);
						bottom = exp(bottom);
					}
					double A = (top-bottom)/2;
					double s0 = (right-left)/8;
					double x0 = 0.5*(left+right)-s0;
					double B = (top-bottom)/2;
					double s1 = (right-left)/8;
					double x1 = 2*s1;
					double a = bottom+A/4;
					double b = 0;
					string function_definition = "A*gauss(x-x0,s0)/gauss(s0,s0)+B*gauss(x-x1-x0,s1)/gauss(s1,s1)+a+(x-x0)*b/x1 ";
					string parameter_definition = "[\"A=" ~ A.to!string ~ "\",\"s0=" ~ s0.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"B=" ~ B.to!string ~ "\",\"s1=" ~ s1.to!string ~ "\",\"x1=" ~ x1.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ";
					string handle_definition = "[x0,a]([s0,A][x1,b]([s1,B]))";
					string result_definition = "[\"counts0=A/gauss(s0,s0)/binwidth\",\"counts1=B/gauss(s1,s1)/binwidth\",\"sigma0=s0\",\"sigma1=s1\",\"pos0=x0\",\"pos1=x0+x1\"]";
					string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~" "~ (loglikelihood?"true":"false");
					import cmdline;
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
						"funct "~funcname~" "~function_definition~" "~parameter_definition~" "~handle_definition~" "~ fullname~ " [\""~ gatename ~ "\"] " ~ result_definition ~  " " ~ dragupdate_and_loglikelihood ~ "\n" ~
						"show      "~gatename~" "~main_window.name ~ "\n" ~
						"show      "~funcname~" "~main_window.name;

					import std.stdio;
					writeln(command);
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit possible");
					cannot_project.show();
				}
			}
		}
	}

	void create_fitter_gauss_parabolic(bool dragupdate = true, bool loglikelihood = false) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					import std.stdio;
					string fitname;
					for (int i = 0;;++i) {
						fitname = (loglikelihood?"_logLfit_":"_chi2fit_");
						fitname ~= i.to!string;
						import fairy;
						if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
					}
					writeln("found selected fit data source: ", fullname);
					auto gatename = fullname ~ fitname ~ "/gate";
					auto funcname = fullname ~ fitname ~ "/function";
					auto left  = main_window.canvas.transform[0].min; 
					auto right = main_window.canvas.transform[0].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					auto bottom  = main_window.canvas.transform[1].min; 
					auto top     = main_window.canvas.transform[1].max;
					if (main_window.canvas.transform[1].logscale) {
						import std.math;
						top    = exp(top);
						bottom = exp(bottom);
					}
					double A = (top-bottom)/2;
					double s = (right-left)/8;
					double a = bottom+A/4;
					double b = 0;
					double c = 0;
					double x0 = 0.5*(left+right);
					string function_definition = "A*gauss(x-x0,s)/gauss(s,s)+a+b*(x-x0)+c*(x-x0)*(x-x0)";
					string parameter_definition = "[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\",\"c=" ~ b.to!string ~ "\"] ";
					string handle_definition = "[x0,a]([s,A])";
					string result_definition = "[\"counts=A/gauss(s,s)/binwidth\",\"area=A/gauss(s,s)\",\"sigma=s\",\"FWHM=s*2.35482\",\"pos=x0\"]";
					string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~" "~ (loglikelihood?"true":"false");
					import cmdline;
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
						"funct "~funcname~" "~function_definition~" "~parameter_definition~" "~handle_definition~" "~ fullname~ " [\""~ gatename ~ "\"] " ~ result_definition ~  " " ~ dragupdate_and_loglikelihood ~ "\n" ~
						"show      "~gatename~" "~main_window.name ~ "\n" ~
						"show      "~funcname~" "~main_window.name;

					import std.stdio;
					writeln(command);
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit possible");
					cannot_project.show();
				}
			}
		}
	}

	void create_fitter_gaussian_folded_exponential(bool dragupdate = true, bool loglikelihood = false) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					import std.stdio;
					string fitname;
					for (int i = 0;;++i) {
						fitname = (loglikelihood?"_logLfit_":"_chi2fit_");
						fitname ~= i.to!string;
						import fairy;
						if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
					}
					writeln("found selected fit data source: ", fullname);
					auto gatename = fullname ~ fitname ~ "/gate";
					auto funcname = fullname ~ fitname ~ "/function";
					auto left  = main_window.canvas.transform[0].min; 
					auto right = main_window.canvas.transform[0].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					auto bottom  = main_window.canvas.transform[1].min; 
					auto top     = main_window.canvas.transform[1].max;
					if (main_window.canvas.transform[1].logscale) {
						import std.math;
						top    = exp(top);
						bottom = exp(bottom);
					}
					double A = (top-bottom)/4;
					double s = -1*(right-left)/8;
					double t = -s*2;
					double a = bottom+A/4;
					double b = 0;
					double x0 = 0.5*(left+right);
					string function_definition = "A*gex(x-x0,s,t)/gex(t,s,t)+a+b*(x-x0)/s";
					string parameter_definition = "[\"A=" ~ A.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"t=" ~ t.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ";
					string handle_definition = "[x0,a]([t,A][s,b])";
					string result_definition = "[\"counts=A/gex(t,s,t)/binwidth\",\"area=A/gex(t,s,t)\",\"sigma=s\",\"tau=t\",\"pos=x0\"]";
					string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~" "~ (loglikelihood?"true":"false");
					import cmdline;
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
						"funct "~funcname~" "~function_definition~" "~parameter_definition~" "~handle_definition~" "~ fullname~ " [\""~ gatename ~ "\"] " ~ result_definition ~  " " ~ dragupdate_and_loglikelihood ~ "\n" ~
						"show      "~gatename~" "~main_window.name ~ "\n" ~
						"show      "~funcname~" "~main_window.name;

					import std.stdio;
					writeln(command);
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit possible");
					cannot_project.show();
				}
			}
		}
	}

	void create_fitter_gauss_with_tail(bool dragupdate = true, bool loglikelihood = false) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					import std.stdio;
					string fitname;
					for (int i = 0;;++i) {
						fitname = (loglikelihood?"_logLfit_":"_chi2fit_");
						fitname ~= i.to!string;
						import fairy;
						if (!(fullname~fitname~"/gate" in fairy.session.items) && !(fullname~fitname~"/function" in fairy.session.items)) break;
					}
					writeln("found selected fit data source: ", fullname);
					auto gatename = fullname ~ fitname ~ "/gate";
					auto funcname = fullname ~ fitname ~ "/function";
					auto left  = main_window.canvas.transform[0].min; 
					auto right = main_window.canvas.transform[0].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					auto bottom  = main_window.canvas.transform[1].min; 
					auto top     = main_window.canvas.transform[1].max;
					if (main_window.canvas.transform[1].logscale) {
						import std.math;
						top    = exp(top);
						bottom = exp(bottom);
					}
					double A = (top-bottom)/4;
					double B = (top-bottom)/4;
					double s = -1*(right-left)/8;
					double t = -s*2;
					double a = bottom+A/4;
					double b = 0;
					double x0 = 0.5*(left+right);
					string function_definition = "A*gauss(x-x0,s)/gauss(s,s)+B*gex(x-x0,s,t)/gex(t,s,t)+a+b*(x-x0)";
					string parameter_definition = "[\"A=" ~ A.to!string ~ "\",\"B=" ~ B.to!string ~ "\",\"s=" ~ s.to!string ~ "\",\"t=" ~ t.to!string ~ "\",\"x0=" ~ x0.to!string ~ "\",\"a=" ~ a.to!string ~ "\",\"b=" ~ b.to!string ~ "\"] ";
					string handle_definition = "[x0,a]([s,A][t,B])";
					string result_definition = "[\"counts=(A/gauss(s,s)+B/gex(t,s,t))/binwidth\",\"area=A/gauss(s,s)+B/gex(t,s,t)\",\"sigma=s\",\"FWHM=s*2.35482\",\"tau=t\",\"pos=x0\"]";
					string dragupdate_and_loglikelihood = (dragupdate?"true":"false") ~" "~ (loglikelihood?"true":"false");
					import cmdline;
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~"\n"~
						"funct "~funcname~" "~function_definition~" "~parameter_definition~" "~handle_definition~" "~ fullname~ " [\""~ gatename ~ "\"] " ~ result_definition ~  " " ~ dragupdate_and_loglikelihood ~ "\n" ~
						"show      "~gatename~" "~main_window.name ~ "\n" ~
						"show      "~funcname~" "~main_window.name;

					import std.stdio;
					writeln(command);
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit possible");
					cannot_project.show();
				}
			}
		}
	}


	void hist2d_projection_xy(char xy) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate;
				auto source = cast(Hist2ProjectionSource)session.items[fullname].item;
				if (source !is null && source.projection_data_ready()) {
					import std.stdio;
					//writeln("found selected projection source: ", fullname);
					auto gatename = fullname ~ "/"~xy~"_gate";
					auto projname = fullname ~ "/"~xy~"_projection";
					int dim = (xy=='x')?1:0;
					auto left  = main_window.canvas.transform[dim].min; 
					auto right = main_window.canvas.transform[dim].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8; 
					if (main_window.canvas.transform[dim].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					import cmdline;
					xy = (xy=='x')?'y':'x';
					string windowname;
					foreach(n  ;0..100) {
						windowname = "projection"~n.to!string;
						if ((windowname in GtkGui.main_windows) is null) break;
					}
					string command =
						"gate1d "~gatename~" "~left.to!string~" "~right.to!string~" "~xy~"\n"~
						"hist2projector "~projname~" "~fullname~" "~gatename~"\n"~
						"win       "~windowname~"\n"~
						"show      "~projname~" "~windowname~"\n"~
						"winfastpoll "~windowname~"\n"~
						"autoscale "~windowname~" y"~"\n"~
						"winfit    "~windowname~"\n"~
						"colorbar  "~windowname~"\n"~
						"show      "~gatename~" "~main_window.name;
					thisTid.send(cmdline.Command(command, thisTid));									
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window, 
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no 2d projection possible");
					cannot_project.show();
				}
			}
		}
	}

	// Like hist2d_projection_xy(), but also auto-creates n_backgrounds (1 or 2) same-width 1D
	// gates adjacent to the peak gate along the same axis -- one on the "far" side (right of the
	// peak for an x-direction/"project y" gate, above it for a y-direction/"project x" gate), or
	// one on each side for n_backgrounds==2 -- and creates a Hist2ProjectionBg instead of a plain
	// Hist2Projection. Gates placed this way may end up partially or fully outside the
	// histogram's range (e.g. if the peak sits near an edge); Hist2ProjectionBg already handles
	// that gracefully (clamped, or dropped if left with no valid bins), so no extra care is
	// needed here.
	void hist2d_projection_bg_xy(char xy, int n_backgrounds) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm, std.array;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate;
				auto source = cast(Hist2ProjectionSource)session.items[fullname].item;
				if (source !is null && source.projection_data_ready()) {
					auto peak_gatename = fullname ~ "/"~xy~"_peak_gate";
					auto projname = fullname ~ "/"~xy~"_projection_bg";
					int dim = (xy=='x')?1:0;
					auto left  = main_window.canvas.transform[dim].min;
					auto right = main_window.canvas.transform[dim].max;
					auto w = right-left;
					left += 3*w/8;
					right -= 3*w/8;
					if (main_window.canvas.transform[dim].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					double width = right-left;
					// a visible gap between the peak and each background region, so their default
					// placement doesn't look like one contiguous region -- a quarter of the
					// peak's own width reads clearly without pushing the backgrounds too far out.
					double gap = width/4;
					char gate_direction = (xy=='x')?'y':'x';

					import cmdline;
					string windowname;
					foreach(n; 0..100) {
						windowname = "projection"~n.to!string;
						if ((windowname in GtkGui.main_windows) is null) break;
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
						"winfastpoll "~windowname~"\n"~
						"autoscale "~windowname~" y"~"\n"~
						"winfit    "~windowname~"\n"~
						"colorbar  "~windowname~"\n"~
						"show      "~peak_gatename~" "~main_window.name;
					foreach(bgname; bg_gatenames) command2 ~= "\nshow      "~bgname~" "~main_window.name;
					thisTid.send(cmdline.Command(command~command2, thisTid));
				} else {
					import gtk.MessageDialog;
					auto cannot_project = new MessageDialog(main_window,
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no 2d projection possible");
					cannot_project.show();
				}
			}
		}
	}

	// Creates a peak gate + 2 background gates (positioned exactly like hist2d_projection_bg_xy()
	// with n_backgrounds==2, but always along x since this works on a 1D FitDataSource, not a 2D
	// histogram -- there's only one axis), a background-fit Function of the given shape (no
	// handles, start parameters 1/0/0 for the constant/linear/quadratic coefficients), and a
	// Hist1Integral tying them together, then shows all of it in the *current* window (unlike
	// hist2d_projection_bg_xy(), there's no separately-shaped projection result needing its own
	// window -- this is just an overlay on the already-displayed source, same as the existing
	// chi^2/log-L fit menu entries).
	void integrate_bg_xy(string functype) {
		foreach(selected_iter; getSelectedIters()) {
			auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
			import std.conv, std.algorithm, std.array;
			import fairy, ui;
			if (session.items.byKey.canFind(fullname)) {
				import histogram, gate, functions;
				auto source = cast(FitDataSource)session.items[fullname].item;
				if (source !is null) {
					string fitname;
					for (int i = 0;;++i) {
						fitname = "_integral_" ~ functype ~ "_";
						fitname ~= i.to!string;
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
					if (main_window.canvas.transform[0].logscale) {
						import std.math;
						left = exp(left);
						right = exp(right);
					}
					double width = right-left;
					double gap = width/4;

					string function_definition, parameter_definition;
					if (functype == "constant") {
						// "+0*x" (not a bare "a") so "x" is still a registered parameter --
						// Function.fit() looks up its index unconditionally, and would throw if
						// "x" never appeared in the expression at all. The literal 0 coefficient
						// (not a fit parameter) keeps the function genuinely constant.
						function_definition = "a+0*x";
						parameter_definition = "[\"a=1\"]";
					} else if (functype == "linear") {
						function_definition = "a+b*x";
						parameter_definition = "[\"a=1\",\"b=0\"]";
					} else { // quadratic
						function_definition = "a+b*x+c*x*x";
						parameter_definition = "[\"a=1\",\"b=0\",\"c=0\"]";
					}

					import cmdline;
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
				} else {
					import gtk.MessageDialog;
					auto cannot_integrate = new MessageDialog(main_window,
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.ERROR,
						              GtkButtonsType.NONE,
						              "no fit data source possible");
					cannot_integrate.show();
				}
			}
		}
	}

	void remove_all_selected() {
		string[] names;
		foreach(selected_iter; getSelectedIters()) {
			names ~= treestore.getString(selected_iter, COLUMN_FULLNAME);
		}
		//import ui;
		//ui.rms(names);
		foreach(name, window; GtkGui.main_windows) {
			window.item_view._inhibit_remove_empty_paths = true;
		}
		foreach(name; names) {
			try {
				import ui;
				if (name !is null) ui.rm(name);
			} catch (Exception e) {
				import std.stdio;
				writeln("cannot remove " ~ name ~": " ~ e.msg);
			}
		}
		foreach(name, window; GtkGui.main_windows) {
			window.item_view._inhibit_remove_empty_paths = false;
			window.item_view.removeEmptyPaths();
		}
	}
	void show_all_selected() {
		string[] names; 
		foreach(selected_iter; getSelectedIters()) {
			names ~= treestore.getString(selected_iter, COLUMN_FULLNAME);
		}
		foreach(name; names) {
			try {
				import ui;
				if (name !is null) ui.show(name, main_window.name, "true", false);
			} catch (Exception e) {
				import std.stdio;
				writeln("cannot show " ~ name ~": " ~ e.msg);
			}
		}
		import ui;
		ui.update_window_gui(main_window.name, true);
	}
	void show_selected_in_new_window() {
		string[] names;
		foreach(selected_iter; getSelectedIters()) {
			auto name = treestore.getString(selected_iter, COLUMN_FULLNAME);
			if (name !is null) names ~= name;
		}
		if (names.length == 0) return;

		import ui, std.conv;
		string window_name;
		// same naming scheme as the "new window" action (win.new_window) above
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
				writeln("cannot show " ~ name ~": " ~ e.msg);
			}
		}
		ui.update_window_gui(window_name, true);
	}
	void show_all_recursive() {
		string[] names; 
		foreach(selected_iter; getSelectedIters()) {
			bool active = true;
			iterate_children_depth_first(&active, treestore, selected_iter, 0,
				(bool* force_active, string full_name, TreeStore treestore, TreeIter iter, int nothing) { 
					switch_iter(treestore, iter, plotwidget, force_active, false);
				});
		}
		import ui;
		ui.update_window_gui(main_window.name, true);		
	}

	void hide_all_selected() {
		string[] names; 
		foreach(selected_iter; getSelectedIters()) {
			names ~= treestore.getString(selected_iter, COLUMN_FULLNAME);
		}
		foreach(name; names) {
			try {
				import ui;
				if (name !is null) ui.show(name, main_window.name, "false", false);
			} catch (Exception e) {
				import std.stdio;
				writeln("cannot show " ~ name ~": " ~ e.msg);
			}
		}
		import ui;
		ui.update_window_gui(main_window.name, true);		
	}
	void hide_all_recursive() {
		string[] names; 
		foreach(selected_iter; getSelectedIters()) {
			bool active = false;
			iterate_children_depth_first(&active, treestore, selected_iter, 0,
				(bool* force_active, string full_name, TreeStore treestore, TreeIter iter, int nothing) { 
					switch_iter(treestore, iter, plotwidget, force_active, false);
				});
		}
		import ui;
		ui.update_window_gui(main_window.name, true);		
	}

	void reset_all_selected() {
		string[] names; 
		foreach(selected_iter; getSelectedIters()) {
			names ~= treestore.getString(selected_iter, COLUMN_FULLNAME);
		}
		foreach(name; names) {
			try {
				import ui;
				if (name !is null) ui.reset(name);
			} catch (Exception e) {
				import std.stdio;
				writeln("cannot show " ~ name ~": " ~ e.msg);
			}
		}
	}
	void reset_all_recursive() {
		import ui;
		foreach(selected_iter; getSelectedIters()) {
			string full_name = treestore.getString(selected_iter, COLUMN_FULLNAME);
			if (full_name !is null && full_name.length > 0) {
				try { if (full_name !is null) ui.reset(full_name); } catch (Exception e) { }
			} 
			iterate_children_depth_first(null, treestore, selected_iter, 0,
				(bool* dummy, string full_name, TreeStore treestore, TreeIter iter, int nothing) {
					try { if (full_name !is null) ui.reset(full_name); } catch (Exception e) { }
				});
		}
	}


	// handles a click on a row's checkbox (filter_path is relative to filtermodel, the view's
	// current model, e.g. "2:4:1"). Extracted out of the CellRendererToggle "toggled" signal
	// handler (see the constructor) so it can also be driven directly, e.g. by tests.
	import gtk.TreePath;
	void toggle_item_checkbox(TreePath filter_path) {
		import gtk.TreeIter;
		import std.typecons;
		// convert once to a treestore-relative path here, and do everything below purely in
		// terms of treestore, whose parent/child structure is unaffected by filtering.
		auto path = filtermodel.convertPathToChildPath(filter_path);
		version(gtk3) {
			auto iter = scoped!TreeIter(treestore, path);
		} else {
			TreeIter iter;
			treestore.getIter(iter, path);
		}
		// recursively toggle children (only if iter is not an acutal item)
		auto is_item = treestore.getInt(iter, COLUMN_IS_ITEM); // gtk3/gtk4 compatibility/convenience function
		bool active = switch_iter(treestore, iter, plotwidget, null, false);
		if (!is_item) { // only recurse for non-items
			iterate_children_depth_first(&active, treestore, iter, 0,
				(bool* force_active, string full_name, TreeStore treestore, TreeIter iter, int nothing) {
					// a folder checkbox click should only affect the children currently visible
					// under the active filter -- a user filtering down to a handful of items and
					// then clicking a folder's checkbox naturally expects only those to be
					// affected, not every item hidden by the filter. COLUMN_FILTER_VISIBLE already
					// reflects the combined text/regex/"shown" filter state (see
					// recompute_filter_visibility()), and is just "true" for everyone when no
					// filter is active, so this is a no-op in that case.
					if (!treestore.getBool(iter, COLUMN_FILTER_VISIBLE)) return;
					switch_iter(treestore, iter, plotwidget, force_active, false);
				});
		}
		import ui;
		ui.update_window_gui(main_window.name, false);

		// check if a parent has to be toggled (walk up treestore's own hierarchy, one level
		// at a time, independent of the current filter)
		auto ancestor_path = path.copy();
		while (ancestor_path.getDepth() > 1) {
			ancestor_path.up();
			version(gtk3) {
				iter = scoped!TreeIter(treestore, ancestor_path);
			} else {
				treestore.getIter(iter, ancestor_path);
			}
			is_item = treestore.getInt(iter, COLUMN_IS_ITEM); // gtk3/gtk4 compatibility/convenience function
			if (!is_item) {
				struct Children {
					bool all_set = true;
					bool none_set = true;
				}
				Children children;
				iterate_children_depth_first(&active, treestore, iter, &children,
					(bool* force_active, string full_name, TreeStore treestore, TreeIter iter, Children *children) {
						auto child_active = treestore.getInt(iter, COLUMN_VISUALIZED);
						if (child_active) children.none_set = false;
						if (!child_active) children.all_set = false;
				});
				if (children.none_set) {
					version (gtk3) {
						treestore.setValue(iter, COLUMN_VISUALIZED, 0);
					}
					version (gtk4) {
						import gobject.Value, std.typecons;
						treestore.setValue(iter, COLUMN_VISUALIZED, scoped!Value(0));
					}
				}
				if (children.all_set) {
					version (gtk3) {
						treestore.setValue(iter, COLUMN_VISUALIZED, 1);
					}
					version (gtk4) {
						import gobject.Value, std.typecons;
						treestore.setValue(iter, COLUMN_VISUALIZED, scoped!Value(1));
					}
				}
			}
		}
		recompute_filter_visibility(); // COLUMN_VISUALIZED may have changed, which the "shown" filter depends on
	}

	this(PlotWidget pw, MainWindow mainwindow) {
		plotwidget = pw;
		main_window = mainwindow;
	                               // NAME        FULLNAME        IS_ITEM    VISUALIZED  FILTER_VISIBLE
		treestore = new TreeStore([ GType.STRING , GType.STRING , GType.INT , GType.INT , GType.BOOLEAN ]);
		super(treestore);
		// the view displays filtermodel, not treestore directly, so that rows can be hidden by the
		// filter bar (see recompute_filter_visibility() below) without touching treestore's actual
		// content -- setVisibleColumn() ties a row's visibility directly to COLUMN_FILTER_VISIBLE.
		filtermodel = new TreeModelFilter(treestore, null);
		filtermodel.setVisibleColumn(COLUMN_FILTER_VISIBLE);
		setModel(filtermodel);
		setVexpand(true);
		import gtk.TreeViewColumn, gtk.CellRendererText, gtk.CellRendererToggle;
		auto text_renderer = new CellRendererText;
		auto color_renderer = new CellRendererText;
		auto toggle_renderer = new CellRendererToggle;
		toggle_renderer.addOnToggled( delegate void(string p, CellRendererToggle crt){
			import gtk.TreePath;
			import std.typecons;
			toggle_item_checkbox(scoped!TreePath(p));
		});

		auto column = new TreeViewColumn();
		column.setTitle("Items");
		column.packStart(toggle_renderer, false);
		column.addAttribute(toggle_renderer, "active", COLUMN_VISUALIZED);
		column.packStart(text_renderer, false);
		column.addAttribute(text_renderer, "text", COLUMN_NAME);
		appendColumn(column);

		//appendColumn(new TreeViewColumn("Name", text_renderer,   "text",   COLUMN_NAME));
		//appendColumn(new TreeViewColumn("Show", toggle_renderer, "active", COLUMN_VISUALIZED));
		getSelection().setMode(GtkSelectionMode.MULTIPLE);

		// item name filter bar: typing in filter_entry, or toggling any of the checkboxes,
		// recomputes which rows are visible (see recompute_filter_visibility()). "filter" is the
		// master switch for text filtering; "regex" only changes how the text is interpreted and
		// has no effect while "filter" is unchecked; "shown" is independent of the text filter
		// and restricts the view to items currently shown on this window's canvas; "case
		// sensitive" is unchecked by default (text filtering is case-insensitive by default) and
		// only matters while "filter" is checked.
		filter_bar = new Box(GtkOrientation.HORIZONTAL, 0);
		filter_entry = new Entry();
		filter_entry.setPlaceholderText("filter itemname...");
		if (mainwindow.canvas.filter_entry !is null) filter_entry.setText(mainwindow.canvas.filter_entry);
		filter_entry.setHexpand(true);
		filter_check = new CheckButton("filter");
		if (mainwindow.canvas.filter_active) filter_check.setActive(true);
		regex_check  = new CheckButton("regex");
		if (mainwindow.canvas.filter_regex) regex_check.setActive(true);
		shown_check  = new CheckButton("shown");
		if (mainwindow.canvas.filter_shown) shown_check.setActive(true);
		case_sensitive_check = new CheckButton("case sensitive");
		if (mainwindow.canvas.filter_case_sensitive) case_sensitive_check.setActive(true);
		filter_bar.append(filter_entry);
		filter_bar.append(filter_check);
		filter_bar.append(regex_check);
		filter_bar.append(shown_check);
		filter_bar.append(case_sensitive_check);
		import gtk.EditableIF;
		filter_entry.addOnChanged((EditableIF e){mainwindow.canvas.filter_entry = filter_entry.getText(); recompute_filter_visibility();});
		filter_check.addOnToggled((button){mainwindow.canvas.filter_active      = filter_check.getActive(); recompute_filter_visibility();});
		regex_check.addOnToggled( (button){mainwindow.canvas.filter_regex       = regex_check.getActive(); recompute_filter_visibility();});
		shown_check.addOnToggled( (button){mainwindow.canvas.filter_shown       = shown_check.getActive(); recompute_filter_visibility();});
		case_sensitive_check.addOnToggled( (button){mainwindow.canvas.filter_case_sensitive = case_sensitive_check.getActive(); recompute_filter_visibility();});

		// track user-driven (and programmatic, e.g. expand_all_shown_items()) expand/collapse
		// choices so recompute_filter_visibility() can restore them after a refilter() -- see
		// expanded_state's own comment above.
		import gtk.TreePath;
		addOnRowExpanded(delegate void(TreeIter filterIter, TreePath filterPath, TreeView tv) {
			expanded_state[folder_key(filterIterToChild(filterIter))] = true;
		});
		addOnRowCollapsed(delegate void(TreeIter filterIter, TreePath filterPath, TreeView tv) {
			expanded_state[folder_key(filterIterToChild(filterIter))] = false;
		});

		void nothing() {}
		version(gtk3) {

			// Rebuilds popup_menu from scratch based on the current selection, so that entries
			// only applicable to specific item types (fitting needs a FitDataSource, projection
			// needs a ready Hist2ProjectionSource) or to a single selected row (the marker, which
			// only ever acts on the first selected row anyway, see below) aren't shown at all when
			// they wouldn't do anything useful. Called right before each popup, after the
			// selection has been fixed up to match the row that was right-clicked -- see
			// addOnButtonPress below.
			void rebuild_popup_menu() {
				import std.algorithm, fairy, histogram, functions;
				auto selected = getSelectedIters();
				bool any_fit_source = false;
				bool any_projection_source = false;
				bool any_exportable = false;
				foreach(selected_iter; selected) {
					auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
					if (fullname is null) continue;
					auto item_ptr = fullname in session.items;
					if (item_ptr is null) continue;
					if (cast(FitDataSource)item_ptr.item !is null) any_fit_source = true;
					auto proj = cast(Hist2ProjectionSource)item_ptr.item;
					if (proj !is null && proj.projection_data_ready()) any_projection_source = true;
					if (cast(Hist1Export)item_ptr.item !is null || cast(Hist2Export)item_ptr.item !is null) any_exportable = true;
				}
				bool single_selected = (selected.length == 1);

				create_marker_submenu = new Menu;
				create_marker_submenu.append(new MenuItem( delegate (MenuItem m) {
						foreach(selected_iter; getSelectedIters()) {
							auto fullname = treestore.getString(selected_iter, COLUMN_FULLNAME);
							string markername;
							for (int i = 0; i < 100; ++i) {
								import std.conv;
								markername = fullname~"/marker"~i.to!string;
								import fairy, std.algorithm;
								if (!session.items.byKey.canFind(markername)) break;
							}
							auto left  = main_window.canvas.transform[0].min;
							auto right = main_window.canvas.transform[0].max;
							import ui;
							ui.value(markername, 0.5*(left+right), 'x', markername);
							break;
						}
					}
					, "x-marker", "create a marker that can be moved on the x-axis" ));
				create_marker = new MenuItem( (m)=>nothing, "add marker", "marker options");
				create_marker.setSubmenu(create_marker_submenu);


				chi2_fitting_submenu = new Menu;
				chi2_fitting_submenu.append( new MenuItem( (m) => create_fitter_cauchy(true,false), "cauchy linear-bg", "interactively fit a cuchy function to histogram data" ));
				chi2_fitting_submenu.append( new MenuItem( (m) => create_fitter_gauss(true,false), "gauss linear-bg", "interactively fit a gaussian function to histogram data" ));
				chi2_fitting_submenu.append( new MenuItem( (m) => create_fitter_two_gaussians(true,false), "two gaussians linear-bg", "interactively fit two gaussian functions to histogram data" ));
				chi2_fitting_submenu.append( new MenuItem( (m) => create_fitter_gauss_parabolic(true,false), "gauss quadratic-bg", "interactively fit a gaussian function to histogram data" ));
				chi2_fitting_submenu.append( new MenuItem( (m) => create_fitter_gaussian_folded_exponential(true,false), "gaussian-folded exponential linear-bg", "interactively fit a gaussion folded exponential function to histogram data" ));
				chi2_fitting_submenu.append( new MenuItem( (m) => create_fitter_gauss_with_tail(true,false), "gauss with exponential tail linear-bg", "interactively fit a gaussion function with eponential tail to histogram data" ));
				chi2_fitting = new MenuItem( (m)=>nothing, "chi^2 fit", "fitting options");
				chi2_fitting.setSubmenu(chi2_fitting_submenu);

				loglh_fitting_submenu = new Menu;
				loglh_fitting_submenu.append( new MenuItem( (m) => create_fitter_cauchy(true,true), "cauchy linear-bg", "interactively fit a cauchy function to histogram data" ));
				loglh_fitting_submenu.append( new MenuItem( (m) => create_fitter_gauss(true,true), "gauss linear-bg", "interactively fit a gaussian function to histogram data" ));
				loglh_fitting_submenu.append( new MenuItem( (m) => create_fitter_two_gaussians(true,true), "tow gaussians linear-bg", "interactively fit two gaussian functions to histogram data" ));
				loglh_fitting_submenu.append( new MenuItem( (m) => create_fitter_gauss_parabolic(true,true), "gauss quadratic-bg", "interactively fit a gaussian function to histogram data" ));
				loglh_fitting_submenu.append( new MenuItem( (m) => create_fitter_gaussian_folded_exponential(true,true), "gaussian-folded exponential linear-bg", "interactively fit a gaussion folded exponential function to histogram data" ));
				loglh_fitting_submenu.append( new MenuItem( (m) => create_fitter_gaussian_folded_exponential(true,true), "gauss with exponential tail linear-bg", "interactively fit a gaussion with exponential tail to histogram data" ));
				loglh_fitting = new MenuItem( (m)=>nothing, "log-L fit", "fitting options");
				loglh_fitting.setSubmenu(loglh_fitting_submenu);

				projection_submenu = new Menu;
				projection_submenu.append( new MenuItem( (m) => hist2d_projection_xy('y'), "project y", "interactively project 2d histogram along y axis" ));
				projection_submenu.append( new MenuItem( (m) => hist2d_projection_xy('x'), "project x", "interactively project 2d histogram along x axis" ));
				projection_submenu.append( new MenuItem( (m) => hist2d_projection_bg_xy('y',1), "project y w/ 1 background", "project along y axis, subtracting one background region" ));
				projection_submenu.append( new MenuItem( (m) => hist2d_projection_bg_xy('y',2), "project y w/ 2 backgrounds", "project along y axis, subtracting two background regions" ));
				projection_submenu.append( new MenuItem( (m) => hist2d_projection_bg_xy('x',1), "project x w/ 1 background", "project along x axis, subtracting one background region" ));
				projection_submenu.append( new MenuItem( (m) => hist2d_projection_bg_xy('x',2), "project x w/ 2 backgrounds", "project along x axis, subtracting two background regions" ));
				projection_menu = new MenuItem( (m)=>nothing, "projection", "project the selected 2d histogram onto 1d, with or without background subtraction");
				projection_menu.setSubmenu(projection_submenu);

				integrate_submenu = new Menu;
				integrate_submenu.append( new MenuItem( (m) => integrate_bg_xy("constant"),  "constant-bg",  "fit a constant background around a peak region and integrate it" ));
				integrate_submenu.append( new MenuItem( (m) => integrate_bg_xy("linear"),    "linear-bg",    "fit a linear background around a peak region and integrate it" ));
				integrate_submenu.append( new MenuItem( (m) => integrate_bg_xy("quadratic"), "quadratic-bg", "fit a quadratic background around a peak region and integrate it" ));
				integrate_menu = new MenuItem( (m)=>nothing, "integrate", "fit a background and integrate a peak region of the selected item");
				integrate_menu.setSubmenu(integrate_submenu);

				popup_menu = new Menu;
				if (single_selected) popup_menu.append( create_marker );
				popup_menu.append( new MenuItem( (m) => expand_all_selected(), "expand recursive", "recursively expand all child items" ));
				popup_menu.append( new MenuItem( (m) => copy_selected_to_clipboard(), "copy to clipboard", "copy fullname of all selected items to the clipboard" ));
				popup_menu.append( new MenuItem( (m) => open_properties_for_selected(), "properties", "open a properties window for each selected item" ));
				if (single_selected && any_exportable) {
					popup_menu.append( new MenuItem( (m) => export_selected(), "export", "export the selected 1D/2D histogram to a text file" ));
				}
				if (single_selected && any_projection_source) {
					popup_menu.append( projection_menu );
				}
				if (single_selected && any_fit_source) {
					popup_menu.append( integrate_menu );
				}
				if (any_fit_source) {
					popup_menu.append( chi2_fitting );
					popup_menu.append( loglh_fitting );
				}
				popup_menu.append( new MenuItem( (m) => show_all_recursive(),  "show recursive", "show selected items and their children"));
				popup_menu.append( new MenuItem( (m) => hide_all_recursive(),  "hide recursive", "hide selected items and their children"));
				popup_menu.append( new MenuItem( (m) => reset_all_recursive(), "reset recursive", "reset selected items and their children"));
				popup_menu.append( new MenuItem( (m) => show_all_selected(),   "show", "show selected items"));
				popup_menu.append( new MenuItem( (m) => show_selected_in_new_window(), "show in new window", "create a new window showing only the selected items"));
				popup_menu.append( new MenuItem( (m) => hide_all_selected(),   "hide", "hide only selected items"));
				popup_menu.append( new MenuItem( (m) => reset_all_selected(),  "reset", "reset selected items and"));
				popup_menu.append( new MenuItem( (m) {return;},  "       ", "sepration so that it becomes more unlikely to accidentally click on remove when aiming for clicking on reset"));
				popup_menu.append( new MenuItem( (m) {return;},  "       ", "sepration so that it becomes more unlikely to accidentally click on remove when aiming for clicking on reset"));
				popup_menu.append( new MenuItem( (m) => remove_all_selected(), "remove", "remove selected items"));
			}

			addOnButtonPress(
				delegate bool(GdkEventButton* e, Widget w) {
					if (e.button == 3)	{
						// make sure the row under the cursor is selected before opening the popup,
						// so that the popup menu (e.g. the fitting menu) acts on the item that was
						// right-clicked instead of on a possibly unrelated, previously selected item.
						// if the row under the cursor is already part of the current (possibly
						// multi-row) selection, leave the selection untouched so that right-clicking
						// inside an existing multi-selection still allows batch actions on all of it.
						import gtk.TreePath, gtk.TreeViewColumn;
						TreePath path;
						TreeViewColumn column;
						int cellX, cellY;
						if (getPathAtPos(cast(int)e.x, cast(int)e.y, path, column, cellX, cellY)) {
							auto selection = getSelection();
							if (!selection.pathIsSelected(path)) {
								selection.unselectAll();
								selection.selectPath(path);
							}
						}
						rebuild_popup_menu();
						popup_menu.popup(e.button, e.time);
						popup_menu.showAll();
						return true;
					}
					w.onButtonPressEvent(e);
					return false;
				}
			);
		}

		version(gtk4) {
			menu = new Menu;
			menu.append("expand recursive", "win.expand_all");
			menu.append("hist2d project y", "win.hist2d_projection_y");
			menu.append("hist2d project x", "win.hist2d_projection_x");
			menu.append("show recursive",   "win.show_all_recursive");
			menu.append("hide recursive",   "win.hide_all_recursive");
			menu.append("reset recursive",  "win.reset_all_recursive");
			menu.append("show",             "win.show_all_selected");
			menu.append("hide",             "win.hide_all_selected");
			menu.append("reset",            "win.reset_all_selected");
			menu.append("remove",           "win.remove_selected");

			popup_menu = new PopoverMenu(menu); 
			right_click = new GestureClick;
			addController(right_click);
			right_click.setButton(BUTTON_SECONDARY); 
			right_click.addOnPressed(delegate void(int nPress, double x, double y, GestureClick g) {
				//import std.stdio; writeln("right click");
				auto w = cast(ItemView)g.getWidget();
				// make sure the row under the cursor is selected before opening the popup (see the
				// matching version(gtk3) comment above for why), unless it is already part of the
				// current (possibly multi-row) selection.
				import gtk.TreePath, gtk.TreeViewColumn;
				TreePath path;
				TreeViewColumn column;
				int cellX, cellY;
				if (w.getPathAtPos(cast(int)x, cast(int)y, path, column, cellX, cellY)) {
					auto selection = w.getSelection();
					if (!selection.pathIsSelected(path)) {
						selection.unselectAll();
						selection.selectPath(path);
					}
				}
				w.popup_menu.setParent(w);
				auto rect = GdkRectangle(cast(int)x, cast(int)y, 4,4);
				w.popup_menu.setPointingTo(&rect);
				w.popup_menu.setHasArrow(false);
				w.popup_menu.setPosition(PositionType.BOTTOM);
				w.popup_menu.setVisible(true);
			});
		}

	}

	void show_visualizer(string item_name) {
		import gobject.Value, std.typecons;
		TreeIter iter = find_iter_for_itemname(item_name, treestore);
		treestore.setValue(iter, COLUMN_VISUALIZED, scoped!Value(1));
		fix_parent_checkboxes(iter);
	}
	void hide_visualizer(string item_name) {
		import gobject.Value, std.typecons;
		TreeIter iter = find_iter_for_itemname(item_name, treestore);
		treestore.setValue(iter, COLUMN_VISUALIZED, scoped!Value(0));
		fix_parent_checkboxes(iter);
	}
	void fix_parent_checkboxes(TreeIter iterator) {
		import gobject.Value, std.typecons, std.stdio;
		TreeIter parent = null;
		if (treestore.iterParent(parent, iterator)) {
			//writeln("parent iter found");
			if (!treestore.getInt(parent, COLUMN_IS_ITEM)) {
				//writeln("parent is no item");
				int n_children = treestore.iterNChildren(parent);
				TreeIter iter = null;
				int count = 0;
				bool all_children_visualized = true;
				bool no_child_visualized = true;
				foreach (n ; 0..n_children) {
					if (treestore.iterNthChild(iter, parent, n)) {
						if (treestore.getInt(iter, COLUMN_VISUALIZED) == 0) {
							all_children_visualized = false;
						} else {
							no_child_visualized = false;
						}
					}
				}
				if (all_children_visualized) {
					treestore.setValue(parent, COLUMN_VISUALIZED, scoped!Value(1));
				}
				if (no_child_visualized) {
					treestore.setValue(parent, COLUMN_VISUALIZED, scoped!Value(0));
				}
			}
		}
	}



	// helper function to send visualizers to the plotwidget and update the checkbox in the treeview
	bool switch_iter(TreeStore treestore, TreeIter iter, PlotWidget plotwidget, bool* force_active = null, bool update_window = true) {
		//import app, std.stdio;

		auto active   = treestore.getInt(iter, COLUMN_VISUALIZED); // use a gtk3/gtk4 compatibility/convenience function
		auto fullname = treestore.getString(iter, COLUMN_FULLNAME); // use a gtk3/gtk4 compatibility/convenience function
		// if force_active value is given use it to override the value from the row
		if (force_active is null) { active = !active; } 
		else                      { active = *force_active; }

		version (gtk3) {
			treestore.setValue(iter, COLUMN_VISUALIZED, active);
		} else {
			import gobject.Value, std.typecons;
			treestore.setValue(iter, COLUMN_VISUALIZED, scoped!Value(active));
		}
		if (treestore.getInt(iter, COLUMN_IS_ITEM)) {
			//import std.stdio;
			//writeln(active, " " , fullname);
			import ui;
			ui.show(fullname, main_window.name, active?"true":"false", update_window);
		}
		//// add or remove the visualizer from plotaera
		//auto visualizer = runningSession.getVisualizerForItemName(fullname);
		//if (active) { plotwidget.addVisualizer(fullname, visualizer); }
		//else        { plotwidget.removeVisualizer(fullname); }
		// return the new state of the checkbox
		return cast(bool)active;
	}



	import item;

	// Recomputes COLUMN_FILTER_VISIBLE for every row in treestore, which filtermodel uses
	// (via setVisibleColumn) to decide what to actually display. Bottom-up: an item row is
	// visible if it passes the active filter criteria itself; a folder row is visible if any
	// of its descendants is visible, so that a matching item stays reachable even when the
	// folder containing it doesn't itself match. Call this whenever the filter bar changes, or
	// whenever item names or "shown" (COLUMN_VISUALIZED) state change.
	void recompute_filter_visibility() {
		import gobject.Value, std.typecons;

		bool item_passes_filter(TreeIter iter) {
			if (shown_check.getActive() && treestore.getInt(iter, COLUMN_VISUALIZED) == 0) return false;
			if (filter_check.getActive()) {
				string text = filter_entry.getText();
				if (text.length > 0) {
					string fullname = treestore.getString(iter, COLUMN_FULLNAME);
					if (fullname is null) return false;
					bool case_sensitive = case_sensitive_check.getActive();
					if (regex_check.getActive()) {
						import std.regex;
						try {
							auto re = case_sensitive ? regex(text) : regex(text, "i");
							if (matchFirst(fullname, re).empty) return false;
						} catch (Exception e) {
							// invalid/incomplete regex while typing: don't hide anything until it becomes valid again
						}
					} else {
						import std.algorithm : canFind;
						import std.uni : toLower;
						if (case_sensitive) {
							if (!fullname.canFind(text)) return false;
						} else {
							if (!fullname.toLower.canFind(text.toLower)) return false;
						}
					}
				}
			}
			return true;
		}

		bool visit(TreeIter parent) {
			bool any_descendant_visible = false;
			int n_children = treestore.iterNChildren(parent);
			TreeIter iter = null;
			foreach (n; 0..n_children) {
				if (treestore.iterNthChild(iter, parent, n)) {
					// a row can be BOTH an item and a folder (e.g. a Hist2 that also has
					// gate/projection items nested under it) -- visit() must always recurse so
					// that such a row's children get their own COLUMN_FILTER_VISIBLE computed
					// (a plain `? :` here would skip the recursion whenever the row is an item,
					// stranding its children with a stale value and, since GtkTreeModelFilter
					// hides a whole subtree when its root row is invisible, making an otherwise
					// shown child unreachable whenever the row itself doesn't pass the filter).
					bool self_visible     = treestore.getInt(iter, COLUMN_IS_ITEM) && item_passes_filter(iter);
					bool children_visible = visit(iter); // always called: a no-op (returns false) when iter has no children
					bool visible = self_visible || children_visible;
					treestore.setValue(iter, COLUMN_FILTER_VISIBLE, scoped!Value(visible));
					if (visible) any_descendant_visible = true;
				}
			}
			return any_descendant_visible;
		}
		visit(null);
		filtermodel.refilter();

		// re-apply remembered expand/collapse state -- refilter() above resets every row that
		// was filtered out and is now reappearing back to collapsed (GTK treats it as new), so
		// walk the tree and re-expand whichever folders are remembered as expanded and are
		// currently visible. See expanded_state's own comment for why this is necessary.
		void restore_expanded(TreeIter parent) {
			int n_children = treestore.iterNChildren(parent);
			TreeIter iter = null;
			foreach (n; 0..n_children) {
				if (treestore.iterNthChild(iter, parent, n)) {
					if (!treestore.getInt(iter, COLUMN_IS_ITEM)) {
						auto expanded = folder_key(iter) in expanded_state;
						if (expanded !is null && *expanded) {
							auto filterPath = filtermodel.convertChildPathToPath(treestore.getPath(iter));
							if (filterPath !is null) expandRow(filterPath, false);
						}
						restore_expanded(iter);
					}
				}
			}
		}
		restore_expanded(null);
	}

	void sync_with_session(bool clear = false)
	{
		if (clear) { treestore.clear(); }
		import fairy;
		foreach (itemname, item; session.items) {
			addItem(itemname, item.item);
		}
		recompute_filter_visibility();
	}


	void addItem(string itemname, Item item) {
		import std.array;
		// fix the 'empty root problem' in Linux where the root folder is just the empty string
		string[] parts = itemname.split("/");
		if (parts[0] == "") parts[0] ~= "/";
		// fixing done
		add_item_(itemname, parts, item);
	}

	void add_item_(string fullname, string[] parts, const(Item) item, TreeIter parent = null) 
	{
		import gobject.Value, std.typecons;
		void set_iter(TreeIter iter, string fullname, string[] parts, bool is_shown) {
			// only rows that really refer to items get a fullname assigned // todo: is this desirable?
			if (parts.length > 1) {	fullname = null; }
			int is_item = (parts.length==1);
			// this way of setting the values only works for the string types
			//treestore.set(iter, [COLUMN_FULLNAME, COLUMN_COLOR_TEXT, COLUMN_NAME,   COLUMN_TYPE      ], 
			//	                 [fullname,        (is_item)?"⬤":"", parts[0],      item.typeString()]);
			treestore.setValue(iter, COLUMN_NAME,          scoped!Value(parts[0]));
			treestore.setValue(iter, COLUMN_FULLNAME,      scoped!Value(fullname));
			treestore.setValue(iter, COLUMN_IS_ITEM,       scoped!Value(is_item));
			treestore.setValue(iter, COLUMN_VISUALIZED,    scoped!Value(is_shown?1:0));
			treestore.setValue(iter, COLUMN_FILTER_VISIBLE,scoped!Value(true)); // corrected by the recompute_filter_visibility() call that follows sync_with_session()/addItem()
		}

		//iterate all children of the root nodes and try to find one with the correct prefix of the given fullname
		import std.stdio;
		assert(parts.length > 0);
		int n_children = treestore.iterNChildren(parent);
		TreeIter iter = null;
		TreeIter iter_first, iter_after; // for sorted insertion
		foreach (n ; 0..n_children) {
			if (treestore.iterNthChild(iter, parent, n)) {
				auto name = treestore.getString(iter, COLUMN_NAME); // gtk3/gtk4 compatibility/convenience function
				if (n == 0)          iter_first = iter;
				if (name < parts[0]) iter_after  = iter;
				if (name == parts[0]) {
					import std.algorithm;
					bool shown = main_window.canvas.itemnames.canFind(fullname);
					//writeln("names match: ", name);
					if (parts.length == 1) { return set_iter(iter, fullname, parts, shown); }    // set the iterator (end of recursion)
					else                   { return add_item_(fullname, parts[1..$], item, iter); } // recurse down
				}
			}
		}
		// not found, add new row and sort it to the right place
		treestore.append(iter, parent);
		if (iter_after  !is null) treestore.moveAfter(iter, iter_after);
		else                      treestore.moveBefore(iter, iter_first);
		// set new iterator contents
		import std.algorithm;
		bool shown = main_window.canvas.itemnames.canFind(fullname);
		set_iter(iter, fullname, parts, shown);
		if (parts.length > 1) {
			add_item_(fullname, parts[1..$], item, iter);
		}
	}

	import gtk.TreeModelIF, gtk.TreeIter, gtk.TreeStore;
	int iterate_children_depth_first(F,D)(bool* select, TreeStore treestore, TreeIter parent, D data, F func) {
		int n_children = treestore.iterNChildren(parent);
		TreeIter iter = null;
		int count = 0;
		foreach (n ; 0..n_children) {
			if (treestore.iterNthChild(iter, parent, n)) {
				if( treestore.iterNChildren(parent) ) {
					count += iterate_children_depth_first!(F,D)(select, treestore, iter, data, func);
				}
				auto fullname = treestore.getString(iter, COLUMN_FULLNAME);
				func(select, fullname, treestore, iter, data);
				++count;
			}
		}
		return count;
	}

	// Bidirectional: every item row's checkbox is set to whether it is currently in
	// canvas.itemnames, not just turned on for members (a plain "false"/failed show must also be
	// able to turn a checkbox back off, e.g. after draw_content() drops an item whose visualizer
	// could not be created -- see GtkGui's drawFunc). A single depth-first post-order pass is
	// enough for correctly nested folder checkboxes too: fix_parent_checkboxes(iter) is called for
	// every row, so by the time a folder's own call runs, all of its children (including nested
	// folders) have already had their checkbox state finalized.
	void sync_with_canvas(CanvasProperties* canvas) {
		import gobject.Value, std.typecons, std.algorithm;
		bool dummy = false;
		iterate_children_depth_first(&dummy, treestore, null, canvas.itemnames,
			(bool* force_active, string full_name, TreeStore tree_store, TreeIter iter, string[] itemnames) {
				if (tree_store.getInt(iter, COLUMN_IS_ITEM)) {
					bool shown = itemnames.canFind(full_name);
					tree_store.setValue(iter, COLUMN_VISUALIZED, scoped!Value(shown ? 1 : 0));
				}
				fix_parent_checkboxes(iter);
			});
		recompute_filter_visibility(); // COLUMN_VISUALIZED may have changed, which the "shown" filter depends on
	}

	void expand_all_shown_items(CanvasProperties* canvas) {
		import gobject.Value, std.typecons;
		//auto area = main_window.get_draw_area();
		foreach (name ; canvas.itemnames) {
			TreeIter iter = find_iter_for_itemname(name, treestore);
			//treestore.setValue(iter, COLUMN_VISUALIZED, scoped!Value(1));
			if (iter is null) continue;
			auto path = treestore.getPath(iter);
			if (path is null) continue;
			auto filter_path = filtermodel.convertChildPathToPath(path);
			if (filter_path !is null) expandToPath(filter_path);
			//fix_parent_checkboxes(iter);
		}
	}

	bool _inhibit_remove_empty_paths = false; // when removing multiple items the "remove empty paths" should only be execued once and not after each removed item
	void removeItem(string itemname) {
		TreeIter iter = find_iter_for_itemname(itemname, treestore);
		if (iter !is null) {
			// remove item from plotwidget
			bool activate = false;
			switch_iter(treestore, iter, plotwidget, &activate);
			if (treestore.iterNChildren(iter) > 0) {
				// this iter has children => we cannot remove the row, instead we set fullname to null and color string to ""
				import gobject.Value, std.typecons;
				treestore.setValue(iter, COLUMN_FULLNAME, scoped!Value(""));
				treestore.setValue(iter, COLUMN_IS_ITEM,  scoped!Value(0));
			} else {
				treestore.remove(iter);				
			}
		}
		if (!_inhibit_remove_empty_paths) {
			removeEmptyPaths();
		}
	}
	void removeEmptyPaths() {
		// remove empty paths
		bool dummy = false;
		string[] remove_paths;
		for(;;){
			remove_paths.length = 0;
			iterate_children_depth_first(&dummy, treestore, null, dummy,
				(bool* force_active, string full_name, TreeStore tree_store, TreeIter iter, bool) {

					if (tree_store.iterNChildren(iter) == 0 && tree_store.getInt(iter, COLUMN_IS_ITEM) == 0) {
						remove_paths ~= tree_store.getStringFromIter(iter);
					}
				});
			if (remove_paths.length == 0) {
				break;
			}
			// only prune this window's own treestore: remove_paths was computed from
			// this.treestore, and other windows' treestores are not guaranteed to have
			// the same row indices at this exact path (they are pruned independently
			// via their own removeEmptyPaths() call, see GtkGui.remove_item and
			// remove_all_selected)
			removePathNames(remove_paths);
		}
	}
	void removePathNames(string[] pathNames) {
		// pathNames must be in descending order. we reverse the order to make sure that no path is invalidated after removal
		foreach_reverse(remove_path; pathNames) {
			import std.stdio;
			TreeIter iter;
			treestore.getIterFromString(iter, remove_path);
			treestore.remove(iter);
		}
	}	
	
	// TODO: can this be replaced with iterate_children_depth_first?
	TreeIter find_iter_for_itemname(string itemname, TreeStore treestore, TreeIter parent = null) {
		int n_children = treestore.iterNChildren(parent);
		TreeIter iter = null;
		foreach (n ; 0..n_children) {
			if (treestore.iterNthChild(iter, parent, n)) {
				if( treestore.iterNChildren(iter) ) {
					auto found_iter = find_iter_for_itemname(itemname, treestore, iter);
					if (found_iter !is null) {
						return found_iter;
					}
				}
				string fullname = treestore.getString(iter, COLUMN_FULLNAME);
				if (fullname == itemname) {
					return iter;
				}
			}
		}
		return null;
	}

}

// gtk3 compatibility function.
version(gtk3) {
	import gtk.Box;
	void append(ChildWidget)(Box box, ChildWidget child) {
		box.add(child);
	}
} 


import gtk.Box;
class PlotWidget : Box {
	import gtk.CheckButton, gtk.SpinButton, gtk.Button, gtk.Image;
	import gtk.Label, gtk.Separator, gtk.ToggleButton, gtk.ScrolledWindow;

	string name;
	PlotArea plot_area;
	Box      controls;
	ScrolledWindow controls_scrolled_window; // controls are quite wide, so they are contained in a scrolled window

	// all the control elements
	version(gtk3) {
		import gtk.RadioButton;
		alias CheckOrRadioButton = RadioButton;
		alias CheckOrToggleButton = ToggleButton;
	} else {
		alias CheckOrRadioButton = CheckButton;
		alias CheckOrToggleButton = CheckButton;
	}
	Box         box_refresh;
	CheckButton check_autorefresh;
	CheckButton check_fastrefresh;
	Button      button_refresh;
	Button      button_fit;
	Label       autoscale_label;
	Box         fit_log_labels;
	Box         fit_log_checks_x;
	Box         fit_log_checks_y;
	Box         fit_log_checks_z;
	CheckButton check_autoscale_x, check_autoscale_y, check_autoscale_z;
	Label       log_label;
	CheckButton check_log_x, check_log_y, check_log_z;
	Box         grid_nums_label;
	Box         grid_nums_checks_x;
	Box         grid_nums_checks_y;
	Box         grid_nums_checks_top;
	Box         label_checks;
	Box         fill_stats;
	Box         zoom_box;
	Label       grid_label;
	CheckButton check_grid_x, check_grid_y, check_grid_top;
	CheckButton check_label_x, check_label_y;
	CheckButton check_zoom, check_margin, check_stats;
	CheckButton check_filled;
	Label       nums_label;
	CheckButton check_nums_x, check_nums_y, check_nums_top;
	Box         colorbar_overlay;
	Box         row_col_radios;
	CheckButton check_colorbar;
	CheckOrRadioButton radio_overlay, radio_rowmajor, radio_colmajor; // grouped to form a gtk3 RadioButton
	SpinButton  spin_n_columns;
	version(gtk3) {
		Box         mouse_pos_box;
		Label       mouse_pos;
		Box         mouse_pos_value_box;
		Label       mouse_pos_value;
	} else {
		MousePos    mouse_pos_display;
		double[3] mouse_pos;
		double    mouse_value;
		string    mouse_itemname;
	}

	version(gtk3) {
		void append(ChildWidget)(ChildWidget ch) {
			add(ch);
		}
	}

	void sync_with_canvas(CanvasProperties *canvas) {
		check_autorefresh.setActive(canvas.autorefresh);
		check_fastrefresh.setActive(canvas.fastrefresh);
		check_autoscale_x.setActive(canvas.autoscale[0]);
		check_autoscale_y.setActive(canvas.autoscale[1]);
		check_autoscale_z.setActive(canvas.autoscale[2]);
		check_log_x.setActive(canvas.transform[0].logscale);
		check_log_y.setActive(canvas.transform[1].logscale);
		check_log_z.setActive(canvas.transform[2].logscale);
		check_grid_x.setActive(canvas.grid[0]);
		check_grid_y.setActive(canvas.grid[1]);
		check_grid_top.setActive(canvas.grid_ontop);
		check_nums_x.setActive(canvas.numbers[0]);
		check_nums_y.setActive(canvas.numbers[1]);
		check_nums_top.setActive(canvas.numbers_ontop);
		check_label_x.setActive(canvas.axislabel[0]);
		check_label_y.setActive(canvas.axislabel[1]);
		check_zoom.setActive(canvas.zoom);
		check_margin.setActive(canvas.margin);
		check_stats.setActive(canvas.stats);
		check_filled.setActive(canvas.filled);
		check_colorbar.setActive(canvas.color_bar);
		spin_n_columns.setValue(canvas.columns_or_rows);
		if (canvas.display_mode == DisplayMode.overlay) radio_overlay.setActive(true);
		if (canvas.display_mode == DisplayMode.rows)    radio_rowmajor.setActive(true);
		if (canvas.display_mode == DisplayMode.columns) radio_colmajor.setActive(true);
	}

	this(CanvasProperties *canvas, string window_name) {
		import ui;

		super(GtkOrientation.VERTICAL, 0); // PlotWidget derived from Box
		name = window_name;
		///////////////////////////////////////////////
		// place two top-level widgets
		///////////////////////////////////////////////
		plot_area = new PlotArea(canvas, &setMousePosLabel, &setMousePosLabelValue);
		plot_area.setVexpand(true);
		controls = new Box(GtkOrientation.HORIZONTAL, 0);
		controls_scrolled_window = new ScrolledWindow();
		controls_scrolled_window.setPropagateNaturalWidth(true);
		controls_scrolled_window.setPropagateNaturalHeight(true);
		controls_scrolled_window.setChild(controls);

		append(plot_area);
		append(new Separator(GtkOrientation.HORIZONTAL));
		append(controls_scrolled_window);

		///////////////////////////////////////////////
		// instanciate all the controls
		///////////////////////////////////////////////
		check_autorefresh = new CheckButton("slow");
		check_autorefresh.setActive(canvas.autorefresh);
		check_autorefresh.addOnToggled(
				delegate void(CheckOrToggleButton button) {
					ui.winpoll(name, button.getActive()?"true":"false");
				}
			);
		check_fastrefresh = new CheckButton("auto");
		check_fastrefresh.setActive(canvas.fastrefresh);
		check_fastrefresh.addOnToggled(
				delegate void(CheckOrToggleButton button) {
					ui.winfastpoll(name, button.getActive()?"true":"false");
				}
			);

		button_refresh = new Button();
		button_refresh.setTooltipText("redraw window ('u')");
		button_refresh.addOnClicked((button) => ui.winrefresh(name));

		button_fit = new Button();
		button_fit.setTooltipText("fit all visible items to canvas ('f')");
		button_fit.addOnClicked((button) => ui.winfit(name));

		version(gtk3) {
			import gtk.Image, gtk.c.types;
			auto refresh_image = new Image;
			refresh_image.setFromIconName("view-refresh-symbolic", IconSize.LARGE_TOOLBAR);
			button_refresh.setImage(refresh_image);
			auto fit_image = new Image;
			fit_image.setFromIconName("zoom-fit-best-symbolic", IconSize.LARGE_TOOLBAR);
			button_fit.setImage(fit_image);
		}
		version(gtk4) {
			button_refresh.setIconName("view-refresh-symbolic");
			button_fit.setIconName("zoom-fit-best-symbolic");
		}

		///////////////////////////////////////////////////////
		autoscale_label = new Label("fit");
		check_autoscale_x = new CheckButton("X");
		check_autoscale_y = new CheckButton("Y");
		check_autoscale_z = new CheckButton("Z");
		check_autoscale_x.setActive(canvas.autoscale[0]);
		check_autoscale_y.setActive(canvas.autoscale[1]);
		check_autoscale_z.setActive(canvas.autoscale[2]);
		check_autoscale_x.addOnToggled((button) => autoscale(name, 'x', button.getActive()?"true":"false"));
		check_autoscale_y.addOnToggled((button) => autoscale(name, 'y', button.getActive()?"true":"false"));
		check_autoscale_z.addOnToggled((button) => autoscale(name, 'z', button.getActive()?"true":"false"));

		///////////////////////////////////////////////////////
		log_label = new Label("log");
		check_log_x = new CheckButton("X");
		check_log_y = new CheckButton("Y");
		check_log_z = new CheckButton("Z");
		check_log_x.setActive(canvas.transform[0].logscale);
		check_log_y.setActive(canvas.transform[1].logscale);
		check_log_z.setActive(canvas.transform[2].logscale);
		check_log_x.addOnToggled((button) => logscale(name, 'x', button.getActive()?"true":"false"));
		check_log_y.addOnToggled((button) => logscale(name, 'y', button.getActive()?"true":"false"));
		check_log_z.addOnToggled((button) => logscale(name, 'z', button.getActive()?"true":"false"));

		///////////////////////////////////////////////////////
		grid_label     = new Label("grid");
		check_grid_x   = new CheckButton("X");
		check_grid_y   = new CheckButton("Y");
		check_grid_top = new CheckButton("top");
		check_grid_x.setActive(canvas.grid[0]);
		check_grid_y.setActive(canvas.grid[1]);
		check_grid_top.setActive(canvas.grid_ontop);
		check_grid_x.addOnToggled((button)   => grid(name,  "x",  button.getActive()?"true":"false"));
		check_grid_y.addOnToggled((button)   => grid(name,  "y",  button.getActive()?"true":"false"));
		check_grid_top.addOnToggled((button) => grid(name, "top", button.getActive()?"true":"false"));

		check_label_x   = new CheckButton("xlb");
		check_label_y   = new CheckButton("ylb");

		check_zoom    = new CheckButton("zm");
		check_zoom.setActive(canvas.zoom);
		check_zoom.addOnToggled( (button) => ui.winautozoom(name, button.getActive()?"true":"false"));
		check_margin    = new CheckButton("mg");
		check_margin.setActive(canvas.margin);
		check_margin.addOnToggled( (button) => ui.winmargin(name, button.getActive()?"true":"false"));
		check_stats   = new CheckButton("st");
		check_stats.setActive(canvas.stats);
		check_stats.addOnToggled( (button) => ui.winshowstats(name, button.getActive()?"true":"false"));

		check_filled    = new CheckButton("fill");
		check_filled.setActive(canvas.filled);
		check_filled.addOnToggled( (button) => ui.windrawfilled(name, button.getActive()?"true":"false"));


		nums_label     = new Label("nums");
		check_nums_x   = new CheckButton("X");
		check_nums_y   = new CheckButton("Y");
		check_nums_top = new CheckButton("top");
		check_nums_x.setActive(canvas.numbers[0]);
		check_nums_y.setActive(canvas.numbers[1]);
		check_nums_top.setActive(canvas.numbers_ontop);
		check_nums_x.addOnToggled(  (button) => ui.numbers(name,  "x" , button.getActive()?"true":"false"));
		check_nums_y.addOnToggled(  (button) => ui.numbers(name,  "y" , button.getActive()?"true":"false"));
		check_nums_top.addOnToggled((button) => ui.numbers(name, "top", button.getActive()?"true":"false"));

		check_label_x.setActive(canvas.axislabel[0]);
		check_label_y.setActive(canvas.axislabel[1]);
		check_label_x.addOnToggled(  (button) => ui.label(name,  "x" , button.getActive()?"true":"false"));
		check_label_y.addOnToggled(  (button) => ui.label(name,  "y" , button.getActive()?"true":"false"));


		check_colorbar = new CheckButton("colorbar");
		check_colorbar.setActive(canvas.color_bar);
		check_colorbar.addOnToggled( (button) => ui.colorbar(name, button.getActive()?"true":"false"));


		radio_overlay  = new CheckOrRadioButton("overlay");
		radio_rowmajor = new CheckOrRadioButton("rows");
		radio_colmajor = new CheckOrRadioButton("columns");
		version(gtk3){ 
			radio_colmajor.joinGroup(radio_overlay);
			radio_rowmajor.joinGroup(radio_overlay);
		} else {
			radio_colmajor.setGroup(radio_overlay);
			radio_rowmajor.setGroup(radio_overlay);
		}
		if (canvas.display_mode == DisplayMode.overlay) radio_overlay.setActive(true);
		if (canvas.display_mode == DisplayMode.rows)    radio_rowmajor.setActive(true);
		if (canvas.display_mode == DisplayMode.columns) radio_colmajor.setActive(true);
		radio_overlay.addOnToggled(delegate void(CheckOrToggleButton button) {	if (button.getActive()) ui.overlay(name); });
		radio_rowmajor.addOnToggled(delegate void(CheckOrToggleButton button) {	if (button.getActive()) ui.rows   (name, cast(int)spin_n_columns.getValue); });
		radio_colmajor.addOnToggled(delegate void(CheckOrToggleButton button) {	if (button.getActive()) ui.columns(name, cast(int)spin_n_columns.getValue); });

		spin_n_columns = new SpinButton(1,50,1);
		spin_n_columns.setValue(canvas.columns_or_rows);
		spin_n_columns.addOnValueChanged(
			delegate void(SpinButton button) {
				if (canvas.display_mode == DisplayMode.rows)    ui.rows   (name, cast(int)button.getValue);
				if (canvas.display_mode == DisplayMode.columns) ui.columns(name, cast(int)button.getValue);
			} );

//		///////////////////////////////////////////////////////

		version(gtk3){ 
			mouse_pos = new Label("  x=0\n  y=0");
			mouse_pos.setJustify(GtkJustification.LEFT);
			mouse_pos_box = new Box(GtkOrientation.HORIZONTAL, 0);
			mouse_pos_box.setSizeRequest(150,0);
			mouse_pos_box.append(mouse_pos);
			mouse_pos_value = new Label("\nvalue=nan");
			mouse_pos_value.setUseUnderline(false);
			mouse_pos_value.setJustify(GtkJustification.LEFT);
			mouse_pos_value_box = new Box(GtkOrientation.HORIZONTAL, 0);
			mouse_pos_value_box.setSizeRequest(150,0);
			mouse_pos_value_box.append(mouse_pos_value);
		} else {
			mouse_pos_display = new MousePos(this);
		}


		///////////////////////////////////////////////
		// add all controls into the Box Widget
		///////////////////////////////////////////////
		box_refresh = new Box(GtkOrientation.VERTICAL, 0);
		box_refresh.append(check_fastrefresh);
		box_refresh.append(check_autorefresh);
		controls.append(box_refresh);
		controls.append(button_refresh);
		controls.append(button_fit);

		//controls.append(new Separator(GtkOrientation.VERTICAL));
		fit_log_labels = new Box(GtkOrientation.VERTICAL, 0);
		fit_log_labels.append(autoscale_label);
		fit_log_labels.append(log_label);

		fit_log_checks_x = new Box(GtkOrientation.VERTICAL, 0);
		fit_log_checks_x.append(check_autoscale_x);
		fit_log_checks_x.append(check_log_x);

		fit_log_checks_y = new Box(GtkOrientation.VERTICAL, 0);
		fit_log_checks_y.append(check_autoscale_y);
		fit_log_checks_y.append(check_log_y);

		fit_log_checks_z = new Box(GtkOrientation.VERTICAL, 0);
		fit_log_checks_z.append(check_autoscale_z);
		fit_log_checks_z.append(check_log_z);

		controls.append(fit_log_labels);
		controls.append(fit_log_checks_x);
		controls.append(fit_log_checks_y);
		controls.append(fit_log_checks_z);
		zoom_box = new Box(GtkOrientation.VERTICAL, 0);
		zoom_box.append(check_zoom);
		zoom_box.append(check_margin);
		controls.append(zoom_box);

		controls.append(new Separator(GtkOrientation.VERTICAL));

		grid_nums_label = new Box(GtkOrientation.VERTICAL, 0);
		grid_nums_label.append(grid_label);
		grid_nums_label.append(nums_label);

		grid_nums_checks_x = new Box(GtkOrientation.VERTICAL, 0);
		grid_nums_checks_x.append(check_grid_x);
		grid_nums_checks_x.append(check_nums_x);

		grid_nums_checks_y = new Box(GtkOrientation.VERTICAL, 0);
		grid_nums_checks_y.append(check_grid_y);
		grid_nums_checks_y.append(check_nums_y);

		grid_nums_checks_top = new Box(GtkOrientation.VERTICAL, 0);
		grid_nums_checks_top.append(check_grid_top);
		grid_nums_checks_top.append(check_nums_top);

		label_checks = new Box(GtkOrientation.VERTICAL, 0);
		label_checks.append(check_label_x);
		label_checks.append(check_label_y);

		fill_stats = new Box(GtkOrientation.VERTICAL, 0);
		fill_stats.append(check_filled);
		fill_stats.append(check_stats);


		controls.append(grid_nums_label);
		controls.append(grid_nums_checks_x);
		controls.append(grid_nums_checks_y);
		controls.append(grid_nums_checks_top);
		controls.append(label_checks);
		controls.append(fill_stats);

		colorbar_overlay = new Box(GtkOrientation.VERTICAL, 0);
		colorbar_overlay.append(check_colorbar);
		colorbar_overlay.append(radio_overlay);
		controls.append(colorbar_overlay);
		controls.append(new Separator(GtkOrientation.VERTICAL));
		controls.append(spin_n_columns);
		row_col_radios = new Box(GtkOrientation.VERTICAL, 0);
		row_col_radios.append(radio_rowmajor);
		row_col_radios.append(radio_colmajor);
		controls.append(row_col_radios);

		controls.append(new Separator(GtkOrientation.VERTICAL));
		version (gtk3) {
			controls.append(mouse_pos_box);
			controls.append(mouse_pos_value_box);
		} else {
			controls.append(mouse_pos_display);
		}

	}

	void setMousePosLabel(double x, double y, double z) {
		version (gtk3) {
			import std.format;
			auto label = format("  x=%g\n  y=%g", x,y);
			if (plot_area.painter.draw_selection_box) label = format(" dx=%g\n dy=%g", x,y);
			mouse_pos.setLabel(label);
			mouse_pos.setJustify(GtkJustification.LEFT);
		} else {
			mouse_pos[0] = x;
			mouse_pos[1] = y;
			mouse_pos[2] = z;
			mouse_pos_display.queueDraw();
		}
	}
	void setMousePosLabelValue(double value, string name) {
		version (gtk3) {
			import std.format;
			if (name !is null && name != "") {
				auto label = format(" %s\n value=%g", name, value);
				mouse_pos_value.setLabel(label);
			} else {
				mouse_pos_value.setLabel("");
			}
		} else {
			mouse_value = value;
			mouse_itemname = name;
			mouse_pos_display.queueDraw();
		}
	}	
}

version(gtk4) {

	class MousePos : DrawingArea {
		import gtk.c.types;
		import gtk.c.functions;
		import cairo.c.types;
		import cairo.c.functions;


		extern(C)
		static void drawFuncMouse(GtkDrawingArea* drawingArea, cairo_t* cr, int width, int height, void* userData) {
			//import std.stdio;
			//writeln("mousePosDrawFunc");
			auto plot_widget = cast(PlotWidget)userData;
			GtkAllocation size;
			gtk_widget_get_allocation(cast(GtkWidget*)drawingArea, &size);
			cairo_set_source_rgba(cr, 0,0,0,1);

			cairo_set_font_size(cr, 14);
			static char[256] buffer;
			import core.stdc.stdio;

			snprintf(buffer.ptr, buffer.length, "x = %.9g", plot_widget.mouse_pos[0]);
			cairo_move_to(cr, 20,20);
			cairo_show_text(cr, buffer.ptr);
			cairo_stroke(cr);			

			snprintf(buffer.ptr, buffer.length, "y = %.9g", plot_widget.mouse_pos[1]);
			cairo_move_to(cr, 180,20);
			cairo_show_text(cr, buffer.ptr);
			cairo_stroke(cr);			

			snprintf(buffer.ptr, buffer.length, "z = %.9g", plot_widget.mouse_pos[2]);
			cairo_move_to(cr, 340,20);
			cairo_show_text(cr, buffer.ptr);
			cairo_stroke(cr);			

			if (plot_widget.mouse_value !is double.init) {
				snprintf(buffer.ptr, buffer.length, "value = %.9g", plot_widget.mouse_value);
				cairo_move_to(cr, 20,40);
				cairo_show_text(cr, buffer.ptr);
				cairo_stroke(cr);			
			}

			if (plot_widget.mouse_itemname !is null) {
				import std.string;
				snprintf(buffer.ptr, buffer.length, "%s", plot_widget.mouse_itemname.ptr);
				cairo_move_to(cr, 180,40);
				cairo_show_text(cr, buffer.ptr);
				cairo_stroke(cr);			
			}	}
		extern(C) 
		static void destroyNotifyMouse(void *data) {
		}


		this(PlotWidget plot_widget) {
			setDrawFunc(&drawFuncMouse, cast(void*)plot_widget, &destroyNotifyMouse);
			setSizeRequest(700, 20);
		}
	}
}

//import draw;
import gtk.DrawingArea;
class PlotArea :  DrawingArea, BackendInterface {

	import gtk.c.types;
	import gtk.c.functions;
	import cairo.c.types;
	import cairo.c.functions;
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
	// Cairo's rasterizer uses a fixed-point internal coordinate representation with a much
	// smaller practical safe range than an IEEE double -- coordinates far outside a sane
	// pixel range (whether from NaN/infinity-producing numeric corruption upstream, or just
	// from a legitimate data value whose screen position happens to fall far outside the
	// current, deliberately narrow, viewport) can produce visual corruption and, on some
	// backends, worse. Clamp every coordinate at this boundary -- generous enough (+-100k
	// px) to never visibly affect any real on-screen content, but comfortably inside
	// Cairo's working range regardless of what produced the extreme value upstream.
	private static double clampCoord(double v) pure {
		import std.math : isNaN;
		enum double limit = 1e5;
		if (isNaN(v)) return 0;
		if (v >  limit) return  limit;
		if (v < -limit) return -limit;
		return v;
	}
	override void vertical_line(double x, double y1, double y2) {
		x = clampCoord(x); y1 = clampCoord(y1); y2 = clampCoord(y2);
		cairo_move_to(cr, x, y1);
		cairo_line_to(cr, x, y2);
	}
	override void horizontal_line(double y, double x1, double x2) {
		y = clampCoord(y); x1 = clampCoord(x1); x2 = clampCoord(x2);
		cairo_move_to(cr, x1, y);
		cairo_line_to(cr, x2, y);
	}
	override void line(double x1, double y1, double x2, double y2) {
		x1 = clampCoord(x1); y1 = clampCoord(y1); x2 = clampCoord(x2); y2 = clampCoord(y2);
		cairo_move_to(cr, x1, y1);
		cairo_line_to(cr, x2, y2);
	}
	override void rectangle(double x1, double y1, double x2, double y2)
	{
		x1 = clampCoord(x1); y1 = clampCoord(y1); x2 = clampCoord(x2); y2 = clampCoord(y2);
		cairo_rectangle(cr, x1,y1, x2-x1, y2-y1);
	}
	override void polygon(double[2][] xys) {
		foreach(i,xy;xys) {
			double x = clampCoord(xy[0]), y = clampCoord(xy[1]);
			if (!i) cairo_move_to(cr, x, y);
			else    cairo_line_to(cr, x, y);
		}
		cairo_line_to(cr, clampCoord(xys[0][0]), clampCoord(xys[0][1]));
	}
	override void fill() {
		cairo_fill(cr);
	}
	override void stroke() {
		cairo_stroke(cr);
	}

	import cairo.ImageSurface, cairo.Pattern;
	struct Bitmap {
		uint[] data;
		ImageSurface surface;
		Pattern pattern;
		int w,h;
		int stride;
	}
	Bitmap[ulong] bitmaps;
	ulong bitmap_counter = 0;
	@trusted
	override ulong    create_bitmap(int w, int h) {
		import cairo.ImageSurface, cairo.Pattern;//, gdk.Cairo;
		ulong handle = ++bitmap_counter;

		Bitmap bmp;
		auto stride = ImageSurface.formatStrideForWidth(CairoFormat.ARGB32, w);
		bmp.data = new uint[](w*h);
		bmp.w = w;
		bmp.h = h;
		bmp.stride = stride;		

		bmp.surface = ImageSurface.createForData(cast(ubyte*)bmp.data.ptr, CairoFormat.ARGB32, w, h, stride);
		bmp.pattern = Pattern.createForSurface(bmp.surface);
		bmp.pattern.setFilter(CairoFilter.NEAREST);

		bitmaps[handle] = bmp;
		return handle;
	}
	override void   destroy_bitmap(ulong handle) {
		import cairo.ImageSurface, cairo.Pattern;//, gdk.Cairo;
		bitmaps[handle].data = null;
		bitmaps[handle].pattern.destroy;
		bitmaps[handle].surface.destroy;
		bitmaps.remove(handle);
	}
	@trusted
	override uint[] access_bitmap_data(ulong handle) {
		import cairo.ImageSurface, cairo.Pattern;//, gdk.Cairo;
		return bitmaps[handle].data;
	}
	override void    access_bitmap_done(ulong handle) {
		import cairo.ImageSurface, cairo.Pattern;//, gdk.Cairo;
		bitmaps[handle].surface.destroy;
		bitmaps[handle].pattern.destroy;
		bitmaps[handle].surface = ImageSurface.createForData(cast(ubyte*)bitmaps[handle].data.ptr, CairoFormat.ARGB32, bitmaps[handle].w, bitmaps[handle].h, bitmaps[handle].stride);
		bitmaps[handle].pattern = Pattern.createForSurface(bitmaps[handle].surface);
		bitmaps[handle].pattern.setFilter(CairoFilter.NEAREST);
	}
	override void draw_bitmap(ulong handle, double sx, double sy, double sw, double sh,
		                                  double dx, double dy, double dw, double dh) {
		import cairo.ImageSurface, cairo.Pattern;//, gdk.Cairo;
		cairo_save(cr);
			//cairo_matrix_t mat;
			//cairo_matrix_init(&mat,
			//	1, 1, 
			//	0, 1,
			//	1, 0
			//	);

			cairo_translate(cr, dx,dy);
			cairo_scale(cr, dw/sw, dh/sh);
			cairo_translate(cr,-sx,-sy);
			//cairo_transform(cr,&mat);
			cairo_rectangle(cr, sx,sy, sw,sh);
			cairo_set_source(cr, bitmaps[handle].pattern.getPatternStruct());
			cairo_fill(cr);
		cairo_restore(cr);
	}

	override void need_redraw() {
		queueDraw();
	}

	override void show_mouse_pos(double x, double y, double z) {
		updateMousePosLabel(x,y,z);
	}
	override void show_value(double value, string itemname) {
		updateValue(value, itemname);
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
		cairo_move_to(cr, clampCoord(x), clampCoord(y));
		cairo_show_text(cr, strz);
	}

	version(gtk4) {
		import gtk.EventControllerMotion;
		import gtk.EventControllerScroll, gtk.c.types;
		import gtk.GestureClick, gdk.c.types;
		EventControllerMotion motion_controller;
		EventControllerScroll scroll_controller;
		GestureClick left_click;
		GestureClick right_click;
		GestureClick middle_click;
	}

	this(CanvasProperties *canvas, 
		 void delegate(double,double,double) @trusted updateMousePosLabel_func ,
		 void delegate(double,string) @trusted updateValue_func) 
	{
//		draw_area.drawer = this;
		painter = CanvasPainter(canvas, this);

		updateMousePosLabel = updateMousePosLabel_func;
		updateValue         = updateValue_func;

//		// minimum size of PlotArea
		setSizeRequest(100, 50);

		// make the canvas itself focusable (unlike item_view/plot_widget, which are deliberately
		// kept unfocusable so they don't steal the window's keyboard shortcuts -- see their
		// setCanFocus(false)/setFocusable(false) calls), so that a left click here (below) can
		// grabFocus() and move keyboard focus away from e.g. the item-view filter entry.
		version(gtk3) { setCanFocus(true); }
		version(gtk4) { setFocusable(true); }

		version(gtk3) {
			addOnDraw(&drawCallback);
			addOnMotionNotify(delegate bool(GdkEventMotion *event_motion, Widget w){
				double x = event_motion.x, y = event_motion.y;
				bool ctrl  = (event_motion.state & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (event_motion.state & GdkModifierType.SHIFT_MASK  ) != 0;
				painter.mouse_motion(x,y, cast(PlotArea)w, ctrl, shift);
				return false;
			});
		    addOnButtonPress(delegate bool(GdkEventButton *event_button, Widget w) {
				import gdk.Event;
				int nPress = Event.isDoubleClick(event_button)?2:1;
				PlotArea plot_area = cast(PlotArea)w;
				double x = event_button.x, y = event_button.y;
				bool ctrl  = (event_button.state & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (event_button.state & GdkModifierType.SHIFT_MASK  ) != 0;
				if (event_button.button == 1) {
					this.grabFocus(); // move keyboard focus here, e.g. away from the item-view filter entry
					painter.left_button_pressed (nPress,x,y,this,ctrl,shift);
				}
				if (event_button.button == 2) painter.mid_button_pressed  (nPress,x,y,this,ctrl,shift);
				if (event_button.button == 3) painter.right_button_pressed(nPress,x,y,ctrl,shift);
				return false;
			});
		    addOnButtonRelease(delegate bool(GdkEventButton *event_button, Widget w) {
				import gdk.Event;
				int nPress = Event.isDoubleClick(event_button)?2:1;
				PlotArea plot_area = cast(PlotArea)w;
				double x = event_button.x, y = event_button.y;
				bool ctrl  = (event_button.state & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (event_button.state & GdkModifierType.SHIFT_MASK  ) != 0;
				if (event_button.button == 1) painter.left_button_released (nPress,x,y,ctrl,shift);
				if (event_button.button == 2) painter.mid_button_released  (nPress,x,y,ctrl,shift);		
				if (event_button.button == 3) painter.right_button_released(nPress,x,y,ctrl,shift);
				return false;
			});
			addOnScroll(delegate bool(GdkEventScroll *event_scroll, Widget w) {
				import gdk.Event;
				//double x = event_scroll.x, y = event_scroll.y;
				PlotArea plot_area = cast(PlotArea)w;
				bool ctrl  = (event_scroll.state & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (event_scroll.state & GdkModifierType.SHIFT_MASK  ) != 0;
				final switch(event_scroll.direction)
				{
					case GdkScrollDirection.DOWN:  painter.scroll( 0 , 1, ctrl, shift);  break;
					case GdkScrollDirection.UP:	   painter.scroll( 0 ,-1, ctrl, shift);  break;
					case GdkScrollDirection.LEFT:  painter.scroll(-1 , 0, ctrl, shift);  break;
					case GdkScrollDirection.RIGHT: painter.scroll( 1 , 0, ctrl, shift);  break;
					case GdkScrollDirection.SMOOTH:						 break;
				}
				return true;								
			});


		} 

		version(gtk4) { 
			///////////////////////////////////////////
			// mouse motion
			///////////////////////////////////////////
			setDrawFunc(&drawFunc, cast(void*)this, &destroyNotify);
			// detect mouse motion in the PlotArea
			import gtk.EventControllerMotion;
			motion_controller = new EventControllerMotion();
			//gulong addOnMotion(void delegate(double, double, EventControllerMotion) dlg, ConnectFlags connectFlags=cast(ConnectFlags)0)
			motion_controller.addOnMotion(delegate(double x, double y, EventControllerMotion controller) {
				bool ctrl  = (controller.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (controller.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				mouse_motion(x,y, cast(PlotArea)controller.getWidget(), ctrl, shift);
			});

			addController(motion_controller); 

			///////////////////////////////////////////
			// mouse wheel 
			///////////////////////////////////////////
			import gtk.EventControllerScroll, gtk.c.types;
			scroll_controller = new EventControllerScroll(GtkEventControllerScrollFlags.VERTICAL | 
			                                                   GtkEventControllerScrollFlags.HORIZONTAL);
			scroll_controller.addOnScroll(delegate bool(double dx, double dy, EventControllerScroll controller) {
				bool ctrl  = (controller.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (controller.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				scroll(dx,dy, ctrl, shift);
				return true;
			});
			addController(scroll_controller);


			///////////////////////////////////////////
			// detect mouse clicks in the PlotArea
			///////////////////////////////////////////
			import gtk.GestureClick, gdk.c.types;
			left_click = new GestureClick;
			addController(left_click);
			left_click.setButton(BUTTON_PRIMARY); 
			left_click.addOnPressed(delegate void(int nPress, double x, double y, GestureClick g) {
				bool ctrl  = (g.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (g.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				this.grabFocus(); // move keyboard focus here, e.g. away from the item-view filter entry
				left_button_pressed(nPress,x,y, cast(PlotArea)g.getWidget(), ctrl, shift);
			});
			left_click.addOnReleased(delegate void(int nPress, double x, double y, GestureClick g) {
				bool ctrl  = (g.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (g.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				left_button_released(nPress,x,y, cast(PlotArea)g.getWidget(), ctrl, shift);
			});

			right_click = new GestureClick;
			addController(right_click);
			right_click.setButton(BUTTON_SECONDARY); 
			right_click.addOnPressed(delegate void(int nPress, double x, double y, GestureClick g) {
				bool ctrl  = (g.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (g.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				right_button_pressed(nPress,x,y, cast(PlotArea)g.getWidget(), ctrl, shift);
			});
			right_click.addOnReleased(delegate void(int nPress, double x, double y, GestureClick g) {
				bool ctrl  = (g.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (g.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				right_button_released(nPress, x,y, cast(PlotArea)g.getWidget(), ctrl, shift);
			});

			middle_click = new GestureClick;
			addController(middle_click);
			middle_click.setButton(BUTTON_MIDDLE); 
			middle_click.addOnPressed(delegate void(int nPress, double x, double y, GestureClick g) {
				bool ctrl  = (g.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (g.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				mid_button_pressed(nPress,x,y, cast(PlotArea)g.getWidget(), ctrl, shift);
			});
			middle_click.addOnReleased(delegate void(int nPress, double x, double y, GestureClick g) {
				bool ctrl  = (g.getCurrentEventState() & GdkModifierType.CONTROL_MASK) != 0;
				bool shift = (g.getCurrentEventState() & GdkModifierType.SHIFT_MASK)   != 0;
				mid_button_released(nPress, x,y, cast(PlotArea)g.getWidget(), ctrl, shift);
			});
		}



	}

private:

	CanvasPainter painter;

	version(gtk3) {
		import cairo.Context, cairo.Surface;
		bool drawCallback(Scoped!Context cr, Widget widget) {
			GtkAllocation size;
			getAllocation(size);		
			drawFunc(null, cr.getContextStruct, size.width, size.height, cast(void*)this);
			return true;
		}
	}
	extern(C) 
	static void drawFunc(GtkDrawingArea* drawingArea, cairo_t* cr, int width, int height, void* userData) {
		GtkAllocation size;
		auto plot_area = cast(PlotArea)userData;
		plot_area.getAllocation(size);
		//plot_area.painter.resize(size.width,size.height);
		plot_area.painter.canvas.width = size.width;
		plot_area.painter.canvas.height = size.height;
		plot_area.cr = cr;
		plot_area.painter.draw_content();
		if (plot_area.painter.failed_item_names.length > 0) {
			// an item just failed to show (e.g. its backing file is gone) -- draw_content()
			// already dropped it from canvas.itemnames, so re-sync the itemview's checkboxes to
			// match, whether the show was requested via a checkbox click or the console "show"
			// command (both eventually lead to a redraw here).
			foreach(window; GtkGui.main_windows) {
				if (window.plot_widget.plot_area is plot_area) {
					window.update_from_canvas();
					import gtk.MessageDialog, std.array;
					// GtkMessageType.OTHER (no icon) deliberately avoids ERROR/WARNING/...: those
					// are hooked by the desktop's sound theme (via libcanberra-gtk-module) to play
					// a themed sound on every redraw where a show keeps failing, which besides
					// being noisy can itself error out (e.g. ALSA dmix already in use elsewhere).
					auto failed_items_dialog = new MessageDialog(window,
						              GtkDialogFlags.DESTROY_WITH_PARENT,
						              GtkMessageType.OTHER,
						              GtkButtonsType.NONE,
						              "cannot show item(s):\n" ~ plot_area.painter.failed_item_names.join("\n"));
					failed_items_dialog.show();
					break;
				}
			}
			plot_area.painter.failed_item_names = [];
		}
	}
	extern(C)
	static void destroyNotify(void *data) {
	}

	/////////////////////////////////////////////////////////
	// handle mouse motion and mouse  button press and release
	/////////////////////////////////////////////////////////
	void mouse_motion(double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		painter.mouse_motion(x,y,this,ctrl,shift);
	}
	void right_button_pressed(int nPress, double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		GtkAllocation size;	getAllocation(size);
		//painter.resize(size.width,size.height);
		painter.canvas.width = size.width;
		painter.canvas.height = size.height;
		painter.right_button_pressed(nPress,x,y,ctrl,shift);
	}
	void right_button_released(int nPress, double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		painter.right_button_released(nPress,x,y,ctrl,shift);
	}
	void mid_button_pressed(int nPress, double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		painter.mid_button_pressed(nPress,x,y,this,ctrl,shift);
	}
	void mid_button_released(int nPress, double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		painter.mid_button_released(nPress,x,y,ctrl,shift);
	}
	void left_button_pressed(int nPress, double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		painter.left_button_pressed(nPress,x,y,this,ctrl,shift);
	}
	void left_button_released(int nPress, double x, double y, PlotArea pa, bool ctrl = false, bool shift = false) {
		painter.left_button_released(nPress,x,y,ctrl,shift);
	}
	/////////////////////////////////////////////////////////
	// scrolling functions (mouse wheel)
	/////////////////////////////////////////////////////////
	void scroll(double dx, double dy, bool ctrl = false, bool shift = false) {
		import std.stdio;
		GtkAllocation size;
		getAllocation(size);
		//painter.resize(size.width,size.height);
		painter.canvas.width = size.width;
		painter.canvas.height = size.height;
		painter.scroll(dx, dy, ctrl, shift);
	}

	void delegate(double, double, double) updateMousePosLabel;
	void delegate(double, string) updateValue;


}

// Ctrl-w closes a window, Ctrl-q quits the whole application -- MainWindow has its own full
// keyboard-shortcut handling that already includes this (see handle_keyboard_shortcut()); this
// is the shared logic for the simpler auxiliary windows below, which previously had no
// keyboard handling at all.
import gtk.Window;
private bool handle_close_quit_key(uint keyval, bool ctrl_pressed, Window window) {
	if (!ctrl_pressed) return false;
	if (keyval == 'w') { window.close(); return true; }
	if (keyval == 'q') { import ui; ui.quit(); return true; }
	return false;
}

class KeyboardShortcutWindow : ApplicationWindow
{
	import gtk.Box;
	import gtk.Label;
	import gtk.EventControllerKey;
	EventControllerKey close_quit_key_controller;
	this(Application application) {
		super(application);
		version(gtk3) {
			addOnKeyPress(delegate bool(GdkEventKey* e, Widget w) {
				return handle_close_quit_key(e.keyval, (e.state & GdkModifierType.CONTROL_MASK) != 0, this);
			});
		}
		version(gtk4) {
			close_quit_key_controller = new EventControllerKey();
			close_quit_key_controller.addOnKeyPressed(delegate bool(uint keyval, uint keycode, GdkModifierType mod, EventControllerKey c) {
				return handle_close_quit_key(keyval, (mod & GdkModifierType.CONTROL_MASK) != 0, this);
			});
			this.addController(close_quit_key_controller);
		}

		auto box = new Box(GtkOrientation.VERTICAL,0);
		Label label;
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'> key       action                                                                        </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>-----------------------------------------------------------------------------------------</span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'> Ctrl-n    open new window                                                               </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'> Ctrl-w    close window                                                                  </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'> Ctrl-q    quit program                                                                  </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   u       update content                                                                </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   p       toggle poll mode (aka auto update)                                            </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   f       fit viewport to content                                                       </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   x       toggle auto fit mode on x axis                                                </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   y       toggle auto fit mode on y axis                                                </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   z       toggle auto fit mode on z axis                                                </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   l       toggle logscale mode (affects y or z axis)                                    </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   g       toggle grid                                                                   </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   i       toggle fill mode for 1D histograms                                            </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   t       toggle statistics display for 1D histograms                                   </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   m       toggle zoom mode (only filled bins are considered when fitting the viewport)  </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   o       overlay mode (no tiling, all histograms are drawn on top of each other)       </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   r       row-major mode                                                                </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   c       column-major mode                                                             </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'> 1...9     set number of rows/columns in row-/column-major mode                          </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>   b       toggle color bar                                                              </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'> a,s,d,w   navigate the viewport                                                         </span>");		label.setXalign(0);
		box.append(label = new Label(""));		label.setMarkup("<span font_desc='Monospace 12'>  e,q      zoom in/out                                                                   </span>");		label.setXalign(0);

		add(box);
		showAll();
	}	
}


class AboutWindow : ApplicationWindow
{
	import gtk.Box;
	import gtk.Label;
	import gtk.EventControllerKey;
	EventControllerKey close_quit_key_controller;
	this(Application application) {
		super(application);
		version(gtk3) {
			addOnKeyPress(delegate bool(GdkEventKey* e, Widget w) {
				return handle_close_quit_key(e.keyval, (e.state & GdkModifierType.CONTROL_MASK) != 0, this);
			});
		}
		version(gtk4) {
			close_quit_key_controller = new EventControllerKey();
			close_quit_key_controller.addOnKeyPressed(delegate bool(uint keyval, uint keycode, GdkModifierType mod, EventControllerKey c) {
				return handle_close_quit_key(keyval, (mod & GdkModifierType.CONTROL_MASK) != 0, this);
			});
			this.addController(close_quit_key_controller);
		}

		auto box = new Box(GtkOrientation.VERTICAL,0);
		box.append(new Label(""));
    	box.append(new Label("Fairy: Flexible Analysis of Ionizing Radiation Yields"));
    	box.append(new Label("Copyright (C) 2019-2026 Michael Reese"));
    	box.append(new Label("License GPLv3+: GNU GPL version 3 or later <https://gnu.org/licenses/gpl.html>"));
    	box.append(new Label(""));
		box.append(new Label("This program is free software: you can redistribute it and/or modify"));
		box.append(new Label("it under the terms of the GNU General Public License as published by"));
		box.append(new Label("the Free Software Foundation, either version 3 of the License, or"));
		box.append(new Label("(at your option) any later version."));
		box.append(new Label(""));
		box.append(new Label("This program is distributed in the hope that it will be useful,"));
		box.append(new Label("but WITHOUT ANY WARRANTY; without even the implied warranty of"));
		box.append(new Label("MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the"));
		box.append(new Label("GNU General Public License for more details."));
		box.append(new Label(""));
		add(box);
		showAll();
	}
}


// generic properties editor -- builds its widgets purely from the selected item's Data struct
// via item.d's @SERIALIZE+@EDITABLE introspection (see item.d's FieldVisitor/HasProperties/
// visitEditableFields for how a Data struct opts a field in). Not a SingleWindow!T: several of
// these can be open at once, one per inspected item.
import item;
class PropertiesFieldVisitor : FieldVisitor {
	import gtk.Box, gtk.Label, gtk.SpinButton, gtk.CheckButton, gtk.Entry;
	Box container;
	Item item;
	int count = 0;
	this(Box c, Item it) { container = c; item = it; }

	// called after any field edit -- bumps the item's version (without touching its data, so
	// visualizers that cache by version pick up the change) and redraws. We don't know which
	// window(s), if any, currently show this item, so just redraw all of them; this only runs
	// on an explicit user edit in the properties window, not on every frame, so it's cheap
	// enough to not special-case.
	void commit() {
		import graphics; // for Visual
		auto visual = cast(Visual)item;
		if (visual !is null) visual.overrideVersion(visual.getVersion()+1);
		import fairy;
		fairy.redraw_windows();
	}
	private Box add_row(string name) {
		auto row = new Box(GtkOrientation.HORIZONTAL, 4);
		auto label = new Label(name);
		label.setWidthChars(14);
		label.setXalign(0);
		row.append(label);
		container.append(row);
		return row;
	}
	// GtkSpinButton (and the GtkAdjustment backing it) doesn't cope well with a range anywhere
	// near +-double.max/long.max/ulong.max -- observed as the widget rendering as a solid black
	// rectangle instead of the usual entry+arrows. A bound this generous is already far outside
	// any value a Data struct field in this project actually holds, while staying comfortably
	// inside GtkAdjustment's own working range.
	private enum double SPIN_RANGE = 1e15;
	override void field(string name, ref int value) {
		++count;
		auto row = add_row(name);
		auto spin = new SpinButton(cast(double)int.min, cast(double)int.max, 1);
		spin.setValue(value);
		auto ptr = &value;
		spin.addOnValueChanged((SpinButton sb) { *ptr = sb.getValueAsInt(); commit(); });
		row.append(spin);
	}
	override void field(string name, ref long value) {
		++count;
		auto row = add_row(name);
		auto spin = new SpinButton(-SPIN_RANGE, SPIN_RANGE, 1);
		spin.setValue(cast(double)value);
		auto ptr = &value;
		spin.addOnValueChanged((SpinButton sb) { *ptr = cast(long)sb.getValue(); commit(); });
		row.append(spin);
	}
	override void field(string name, ref ulong value) {
		++count;
		auto row = add_row(name);
		auto spin = new SpinButton(0.0, SPIN_RANGE, 1);
		spin.setValue(cast(double)value);
		auto ptr = &value;
		spin.addOnValueChanged((SpinButton sb) { *ptr = cast(ulong)sb.getValue(); commit(); });
		row.append(spin);
	}
	override void field(string name, ref double value) {
		++count;
		auto row = add_row(name);
		auto spin = new SpinButton(-SPIN_RANGE, SPIN_RANGE, 1);
		spin.setDigits(6);
		spin.setValue(value);
		auto ptr = &value;
		spin.addOnValueChanged((SpinButton sb) { *ptr = sb.getValue(); commit(); });
		row.append(spin);
	}
	override void field(string name, ref bool value) {
		++count;
		auto row = add_row(name);
		auto check = new CheckButton("");
		check.setActive(value);
		auto ptr = &value;
		import gtk.ToggleButton;
		check.addOnToggled((ToggleButton tb) { *ptr = tb.getActive(); commit(); });
		row.append(check);
	}
	override void field(string name, ref string value) {
		++count;
		auto row = add_row(name);
		auto entry = new Entry();
		entry.setText(value);
		entry.setHexpand(true);
		auto ptr = &value;
		// commit on Enter, not on every keystroke, to avoid redrawing mid-typing
		entry.addOnActivate((Entry e) { *ptr = e.getText(); commit(); });
		row.append(entry);
	}
}

class PropertiesWindow : ApplicationWindow
{
	import gtk.Box, gtk.Label, gtk.ScrolledWindow;
	import gtk.EventControllerKey;
	EventControllerKey close_quit_key_controller;
	this(Application application, Item item, string itemname) {
		super(application);
		setTitle("properties: " ~ itemname);
		version(gtk3) {
			addOnKeyPress(delegate bool(GdkEventKey* e, Widget w) {
				return handle_close_quit_key(e.keyval, (e.state & GdkModifierType.CONTROL_MASK) != 0, this);
			});
		}
		version(gtk4) {
			close_quit_key_controller = new EventControllerKey();
			close_quit_key_controller.addOnKeyPressed(delegate bool(uint keyval, uint keycode, GdkModifierType mod, EventControllerKey c) {
				return handle_close_quit_key(keyval, (mod & GdkModifierType.CONTROL_MASK) != 0, this);
			});
			this.addController(close_quit_key_controller);
		}

		auto box = new Box(GtkOrientation.VERTICAL, 4);
		auto has_properties = cast(HasProperties)item;
		if (has_properties !is null) {
			auto visitor = new PropertiesFieldVisitor(box, item);
			has_properties.visitEditableFields(visitor);
			if (visitor.count == 0) has_properties = null; // fall through to the "none" label below
		}
		if (has_properties is null) {
			box.append(new Label("(this item has no editable properties)"));
		}

		auto scrolled = new ScrolledWindow();
		scrolled.setPropagateNaturalWidth(true);
		scrolled.setPropagateNaturalHeight(true);
		scrolled.setChild(box);
		add(scrolled);
		showAll();
	}
}


version(elderpt) {

class ElderPtWindow : ApplicationWindow
{

	version(gtk3) {
		import gtk.RadioButton;
		import gtk.FileChooserButton;
		alias CheckOrRadioButton = RadioButton;
		alias CheckOrToggleButton = ToggleButton;
	} else {
		import gtk.CheckButton;
		import gtk.FileChooserDialog;
		alias CheckOrRadioButton = CheckButton;
		alias CheckOrToggleButton = CheckButton;
		alias FileChooserButton = FileChooserDialog;
	}

	import gtk.Box;
	import gtk.Button;
	import gtk.Label;
	import gtk.Separator;
	import gtk.Entry;
	import gtk.ToggleButton;
	import gtk.Button;
	import std.stdio;
	import glib.Timeout;

	import elderpt;

	//Tid _acquisition_thread;

	Button        _start_acquisition_button;
	Button        _pause_acquisition_button;
	Button        _stop_acquisition_button;
	Label         _status_label;
	Label 		  _rate_label;
	Timeout       _rate_timeout;
	Timeout       _status_update_timeout;
	import gtk.EventControllerKey;
	EventControllerKey close_quit_key_controller;
	FileChooserButton _elder_config_file_chooser_button;
	string _elder_toplevel_config_file;

	Entry           _mbs_source;
	Button          _mbs_source_select_button;
	string[]        _mbs_source_files;
	//void*           _mbs_channel;
	//sMbsFileHeader* _mbs_file_header;
	//bool            _mbs_file_open;
	//bool            _mbs_end_of_file;
	//void*           _elderpt_event;

	bool _end_thread_idle_process = false;


	this(Application application) {
		import ui;


		super(application);
		setDefaultSize( 100, 100 );
		elderpt.state.winopen = true;
		version(gtk3) {
			move(elderpt.state.winpos_x, elderpt.state.winpos_y);
			addOnKeyPress(delegate bool(GdkEventKey* e, Widget w) {
				return handle_close_quit_key(e.keyval, (e.state & GdkModifierType.CONTROL_MASK) != 0, this);
			});
		}
		version(gtk4) {
			close_quit_key_controller = new EventControllerKey();
			close_quit_key_controller.addOnKeyPressed(delegate bool(uint keyval, uint keycode, GdkModifierType mod, EventControllerKey c) {
				return handle_close_quit_key(keyval, (mod & GdkModifierType.CONTROL_MASK) != 0, this);
			});
			this.addController(close_quit_key_controller);
		}

		auto box = new Box(GtkOrientation.VERTICAL,0);

		auto elder_config_file_box = new Box(GtkOrientation.HORIZONTAL,0);
		elder_config_file_box.append(new Label(" ElderPT toplevel config file: "));
		version(gtk3) {
			_elder_config_file_chooser_button = new FileChooserButton("choose file", FileChooserAction.OPEN);
			_elder_config_file_chooser_button.addOnFileSet((button) {
				auto filenamelist = button.getFilenames();
				if (filenamelist !is null) {
					string[]  filenames = filenamelist.toArray!string;
					if (filenames !is null && filenames.length > 0) {
						import ui;
						ui.elderpt("config",filenames[0]);
						//_elder_toplevel_config_file = filenames[0];
					}
				} else {
					_elder_toplevel_config_file = null;
				}
				import std.stdio;
				writeln("config file chosen\'", _elder_toplevel_config_file,"\'");
			});
			elder_config_file_box.append(_elder_config_file_chooser_button);
			box.append(elder_config_file_box);

			auto mbs_source_box = new Box(GtkOrientation.HORIZONTAL,0);
			mbs_source_box.append(new Label(" MBS Source: "));
			_mbs_source = new Entry;
			mbs_source_box.append(_mbs_source);
			_mbs_source_select_button = new Button("Choose file", (widget) {
				import gtk.FileChooserDialog, gtk.Dialog, gtk.FileFilter; 
				auto dialog = new FileChooserDialog("choose MBS source files", /*parent_window=*/this, FileChooserAction.OPEN);
					auto lmd_fiter = new FileFilter; 
					     lmd_fiter.addPattern("*.lmd");
					     lmd_fiter.setName("*.lmd");
					     lmd_fiter.addPattern("*.lmd.gz");
					     lmd_fiter.setName("*.lmd.gz");
					dialog.addFilter(lmd_fiter);
					dialog.setSelectMultiple(true);
					dialog.addOnResponse((int response, Dialog dialog) {
						if (response == ResponseType.OK) {
							import std.algorithm, std.path, std.file, std.string, std.stdio;
							auto cwd = getcwd().fixWindowsPaths();
							auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string.map!(a=>a.fixWindowsPaths().chompPrefix(cwd~"/"));
							string sources;
							import elderpt;
							elderpt.state.sourcename.length = 0; 
							foreach(filename; filenames) { 
								sources ~= filename ~ " ";
								//elderpt.state.sourcename ~= filename; 
							}
							//writeln("sources = ", sources);
							import ui;
							ui.elderpt("source",null,null,sources.strip().split(' '));
							_mbs_source.setText(sources.strip());
						} 
						if (response == ResponseType.CANCEL || response == ResponseType.OK) dialog.close(); 
					});
				dialog.show();

			});
			mbs_source_box.append(_mbs_source_select_button);
			box.append(mbs_source_box);
			auto control_box = new Box(GtkOrientation.HORIZONTAL,0);
			_status_label = new Label(" Stopped ");
			try {
				auto status = ui.elderpt("status");
				if (status == "stopped") _status_label.setLabel(" Stopped ");
				if (status == "running") {
					string active_source = ui.elderpt("current");
					_status_label.setLabel(" Running      " ~ active_source);
				}
				if (status == "done")    _status_label.setLabel(" Done ");
				if (status == "paused")  _status_label.setLabel(" Paused ");
			} catch(Exception e) {}
			_rate_label = new Label(" Rate(evt/s) = 0");
			control_box.append(new Label(" Acquisition Control: "));
			_start_acquisition_button = new Button("start", 
				delegate(Button button) {
					import ui;
					try { 
						import std.stdio;
						import std.string;
						string config_filename = strip(_elder_config_file_chooser_button.getFilename);
						//writeln("config file: ", config_filename);
						string[] sources = _mbs_source.getText().strip.split;
						string source;
						string[] more_sources;
						if (sources.length > 0) {
							source = sources[0];
							more_sources = sources[1..$];
						}
						import std.path;
						auto status = ui.elderpt("status");
						if (status == "stopped") {
							ui.elderpt("start", relativePath(config_filename), source, more_sources);
						} else if (status == "running" || status == "paused" || status == "done") {
							ui.elderpt("restart", relativePath(config_filename), source, more_sources); 
						}   
						string active_source = ui.elderpt("current");
						_status_label.setLabel(" Running      " ~ active_source);
						//_start_acquisition_button.setSensitive(false);
						_start_acquisition_button.setLabel(" restart ");
						_pause_acquisition_button.setLabel(" pause ");
						_pause_acquisition_button.setSensitive(true);
						_stop_acquisition_button.setSensitive(true);
						_mbs_source.setSensitive(false);
						_mbs_source_select_button.setSensitive(false);
						_elder_config_file_chooser_button.setSensitive(false);					
					}
					catch(Exception e) { import std.stdio; writeln("start button error: ", e.msg); }
				});
			_pause_acquisition_button = new Button("pause", delegate(Button button) {
					try { 
						auto status = ui.elderpt("status");
						if (status == "paused") {
							ui.elderpt("continue");
							_status_label.setLabel(" Running ");
							string active_source = ui.elderpt("current");
							_status_label.setLabel(" Running      " ~ active_source);
							_pause_acquisition_button.setLabel(" pause ");
						}
						if (status == "running") {
							ui.elderpt("pause");
							_status_label.setLabel(" Paused ");
							_pause_acquisition_button.setLabel(" continue ");
						}
					}
					catch(Exception e) {}
				});
			try {
				auto status = ui.elderpt("status");
				if (status == "stopped") _pause_acquisition_button.setLabel(" pause ");
				if (status == "running") _pause_acquisition_button.setLabel(" pause ");
				if (status == "paused")  _pause_acquisition_button.setLabel(" continue ");
			} catch(Exception e) {}

			_stop_acquisition_button = new Button("stop", delegate(Button button) {
					import ui;
					try { 
						ui.elderpt("stop"); 
						_status_label.setLabel(" Stopped ");
						_pause_acquisition_button.setLabel(" pause ");
						//_start_acquisition_button.setSensitive(true);
						_start_acquisition_button.setLabel(" start ");
						_stop_acquisition_button.setSensitive(false);
						_pause_acquisition_button.setSensitive(false);	
						_mbs_source.setSensitive(true);
						_mbs_source_select_button.setSensitive(true);
						_elder_config_file_chooser_button.setSensitive(true);

					}
					catch(Exception e) {}
				});

			try {
				import ui;
				auto status = ui.elderpt("status");
				if (status == "stopped") {
					//_start_acquisition_button.setSensitive(true);
					_stop_acquisition_button.setSensitive(false);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(true);
					_mbs_source_select_button.setSensitive(true);
					_elder_config_file_chooser_button.setSensitive(true);					
				}
				if (status == "running") {
					//_start_acquisition_button.setSensitive(false);
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(true);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);					
				}
				if (status == "done") {
					//_start_acquisition_button.setSensitive(false);
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);					
				}
				if (status == "paused") {
					//_start_acquisition_button.setSensitive(false);
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);					
				}
			} catch (Exception e) {}
			control_box.append(_start_acquisition_button);
			control_box.append(_pause_acquisition_button);
			control_box.append(_stop_acquisition_button);
			box.append(control_box);
			box.append(new Separator(GtkOrientation.HORIZONTAL));

			auto status_box = new Box(GtkOrientation.HORIZONTAL,0);
			status_box.append(_status_label);
			box.append(status_box);

			auto rate_box = new Box(GtkOrientation.HORIZONTAL,0);
			rate_box.append(_rate_label);
			box.append(rate_box);
			import gtk.Widget;
			addOnHide(delegate(Widget widget){ 
				//import std.stdio;
				//_end_thread_idle_process = true;
				//if (_acquisition_thread !is Tid.init) {
				//	writeln("send MsgStop() to _acquisition_thread");
				//	_acquisition_thread.send(MsgStop());
				//	if (elderpt_running || elderpt_paused) {
				//		writeln("_acquisition_thread active... wait for MsgStopAck");
				//		receiveTimeout(2000.msecs, (MsgStopAck stopack) { 
				//				import std.stdio;
				//				writeln("received MsgStopAck");
				//			});
				//	}
					
				//}
				//elderpt_running = false;
				//elderpt_paused = false;
				//elderpt_closed = true;



				elderpt.state.winopen = false;
				writeln("exit onHide callback");
			});
			add(box);


			string previous_sources;
			int current_source_request_in_flight = 0;
			string active_source;
			bool check_and_update_status(bool result) {
				string status = ui.elderpt("status"); // check frequently if the status was changed from console user interface
				if (status == "running") {
					// don't use ui.elderpt("current") because it may block
					//string active_source = ui.elderpt("current");
					import elderpt;
					import std.concurrency;
					if (elderpt.running && (current_source_request_in_flight == 0)) {
						elderpt.tid.send(MsgGetCurrentSource());
						++current_source_request_in_flight;
					}
					if (current_source_request_in_flight > 0) {
						import std.datetime;
						if (receiveTimeout(0.msecs, (MsgCurrentSource msg) {active_source = msg.name.dup;})) // receiveTimeout returns false if timeout was hit
						{
							import std.conv;
							--current_source_request_in_flight;
						}
					}
					if (active_source !is null) _status_label.setLabel(" Running      " ~ active_source);
					else                        _status_label.setLabel(" Running ");
					_pause_acquisition_button.setLabel(" pause ");
					//_start_acquisition_button.setSensitive(false);
					_start_acquisition_button.setLabel(" restart ");
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(true);	
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "done") {
					_status_label.setLabel(" Done ");
					_pause_acquisition_button.setLabel(" pause ");
					//_start_acquisition_button.setSensitive(false);
					_start_acquisition_button.setLabel(" restart ");
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(false);	
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "paused") {
					_status_label.setLabel(" Paused ");
					_pause_acquisition_button.setLabel(" continue ");
					//_start_acquisition_button.setSensitive(false);
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(true);	
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "stopped") {
					if (current_source_request_in_flight > 0) {
						import std.concurrency;
						receive((MsgCurrentSource msg) {});
						current_source_request_in_flight--;
					}

					_status_label.setLabel(" Stopped ");
					_pause_acquisition_button.setLabel(" pause ");
					//_start_acquisition_button.setSensitive(true);
					_start_acquisition_button.setLabel(" start ");
					_stop_acquisition_button.setSensitive(false);
					_pause_acquisition_button.setSensitive(false);	
					_mbs_source.setSensitive(true);
					_mbs_source_select_button.setSensitive(true);
					_elder_config_file_chooser_button.setSensitive(true);
				}	
				import std.path;
				string configfile = absolutePath(ui.elderpt("config"));
				import std.stdio;
				//writeln(_elder_config_file_chooser_button.getFilename, "   ", configfile);
				if (_elder_config_file_chooser_button.getFilename != configfile) {
					_elder_config_file_chooser_button.setFilename(configfile);
				}
				import std.array;
				string sources = ui.elderpt("source");
				if (sources !is null && sources != previous_sources) {
					_mbs_source.setText(sources);
					previous_sources = sources;
				}
				return result;
			}
			_status_update_timeout = new Timeout(1000, delegate bool() {
				try {
					return check_and_update_status(true);
				} catch (Exception e) {
				}
				return true;
			});
			// only once immedeately
			new Timeout(10, delegate bool() {
				try {
					return check_and_update_status(false);
				} catch (Exception e) {
				}
				return false;
			});

			int rate_request_in_flight = 0;
			_rate_timeout = new Timeout(100, delegate bool() {
				import elderpt;
				import std.concurrency;
				if (elderpt.running && (rate_request_in_flight == 0)) {
					elderpt.tid.send(MsgGetRate());
					++rate_request_in_flight;
				}
				if (rate_request_in_flight > 0) {
					double rate_result = 0.0;
					import std.datetime;
					if (receiveTimeout(0.msecs, (MsgRate msg) {rate_result = msg.rate;})) // receiveTimeout returns false if timeout was hit
					{
						import std.conv;
						_rate_label.setLabel(" Rate(evt/s) = " ~ rate_result.to!string);
						--rate_request_in_flight;
					}
				}
				if (!elderpt.running) {
					_rate_label.setLabel(" Rate(evt/s) = 0");
				}
				return true;
			});


			showAll();
		} else {
			// nothing yet for gtk4
			//_elder_config_file_chooser_button = new FileChooserButton("choose file", this, FileChooserAction.OPEN);
		}





	}
}

}


// elder's own GUI control window - a close copy of ElderPtWindow just
// above (elder_support.d's own module doc comment on the two, now
// three, ways a config's data can arrive): same file chooser + MBS
// source picker + start/pause/stop controls, calling into ui.elder()
// instead of ui.elderpt() and elder_support's own Msg types instead of
// elderpt's. GTK3 only, same as ElderPtWindow itself (that one's own
// "nothing yet for gtk4" branch, below, is ported unchanged - GTK4
// supporting the elderpt window was never finished either, so there's
// no gap being introduced here that wasn't already there).
version(elder) {

class ElderWindow : ApplicationWindow
{

	version(gtk3) {
		import gtk.RadioButton;
		import gtk.FileChooserButton;
		alias CheckOrRadioButton = RadioButton;
		alias CheckOrToggleButton = ToggleButton;
	} else {
		import gtk.CheckButton;
		import gtk.FileChooserDialog;
		alias CheckOrRadioButton = CheckButton;
		alias CheckOrToggleButton = CheckButton;
		alias FileChooserButton = FileChooserDialog;
	}

	import gtk.Box;
	import gtk.Button;
	import gtk.Label;
	import gtk.Separator;
	import gtk.Entry;
	import gtk.ToggleButton;
	import gtk.Button;
	import std.stdio;
	import glib.Timeout;

	import elder_support;

	Button        _start_acquisition_button;
	Button        _pause_acquisition_button;
	Button        _stop_acquisition_button;
	Label         _status_label;
	Label 		  _rate_label;
	Timeout       _rate_timeout;
	Timeout       _status_update_timeout;
	import gtk.EventControllerKey;
	EventControllerKey close_quit_key_controller;
	FileChooserButton _elder_config_file_chooser_button;
	string _elder_toplevel_config_file;

	Entry           _mbs_source;
	Button          _mbs_source_select_button;
	string[]        _mbs_source_files;

	this(Application application) {
		import ui;

		super(application);
		setDefaultSize( 100, 100 );
		elder_support.state.winopen = true;
		version(gtk3) {
			move(elder_support.state.winpos_x, elder_support.state.winpos_y);
			addOnKeyPress(delegate bool(GdkEventKey* e, Widget w) {
				return handle_close_quit_key(e.keyval, (e.state & GdkModifierType.CONTROL_MASK) != 0, this);
			});
		}
		version(gtk4) {
			close_quit_key_controller = new EventControllerKey();
			close_quit_key_controller.addOnKeyPressed(delegate bool(uint keyval, uint keycode, GdkModifierType mod, EventControllerKey c) {
				return handle_close_quit_key(keyval, (mod & GdkModifierType.CONTROL_MASK) != 0, this);
			});
			this.addController(close_quit_key_controller);
		}

		auto box = new Box(GtkOrientation.VERTICAL,0);

		auto elder_config_file_box = new Box(GtkOrientation.HORIZONTAL,0);
		elder_config_file_box.append(new Label(" Elder toplevel config file: "));
		version(gtk3) {
			_elder_config_file_chooser_button = new FileChooserButton("choose file", FileChooserAction.OPEN);
			_elder_config_file_chooser_button.addOnFileSet((button) {
				auto filenamelist = button.getFilenames();
				if (filenamelist !is null) {
					string[]  filenames = filenamelist.toArray!string;
					if (filenames !is null && filenames.length > 0) {
						import ui;
						ui.elder("config",filenames[0]);
					}
				} else {
					_elder_toplevel_config_file = null;
				}
				import std.stdio;
				writeln("config file chosen\'", _elder_toplevel_config_file,"\'");
			});
			elder_config_file_box.append(_elder_config_file_chooser_button);
			box.append(elder_config_file_box);

			// Only meaningful when fairy itself supplies the raw data
			// (elder_support.d's own module doc comment, "mbsSources
			// given" bullet) - a self-contained config (its own
			// `source` statement) needs none of this; leaving it
			// empty here drives that path instead (ui.elder()'s own
			// doc comment: "omit to drive a self-contained
			// `source`-declaring config").
			auto mbs_source_box = new Box(GtkOrientation.HORIZONTAL,0);
			mbs_source_box.append(new Label(" MBS Source: "));
			_mbs_source = new Entry;
			mbs_source_box.append(_mbs_source);
			_mbs_source_select_button = new Button("Choose file", (widget) {
				import gtk.FileChooserDialog, gtk.Dialog, gtk.FileFilter;
				auto dialog = new FileChooserDialog("choose MBS source files", /*parent_window=*/this, FileChooserAction.OPEN);
					auto lmd_fiter = new FileFilter;
					     lmd_fiter.addPattern("*.lmd");
					     lmd_fiter.setName("*.lmd");
					     lmd_fiter.addPattern("*.lmd.gz");
					     lmd_fiter.setName("*.lmd.gz");
					dialog.addFilter(lmd_fiter);
					dialog.setSelectMultiple(true);
					dialog.addOnResponse((int response, Dialog dialog) {
						if (response == ResponseType.OK) {
							import std.algorithm, std.path, std.file, std.string, std.stdio;
							auto cwd = getcwd().fixWindowsPaths();
							auto filenames = (cast(FileChooserDialog)dialog).getFilenames().toArray!string.map!(a=>a.fixWindowsPaths().chompPrefix(cwd~"/"));
							string sources;
							import elder_support;
							elder_support.state.sourcename.length = 0;
							foreach(filename; filenames) {
								sources ~= filename ~ " ";
							}
							import ui;
							ui.elder("source",null,null,sources.strip().split(' '));
							_mbs_source.setText(sources.strip());
						}
						if (response == ResponseType.CANCEL || response == ResponseType.OK) dialog.close();
					});
				dialog.show();

			});
			mbs_source_box.append(_mbs_source_select_button);
			box.append(mbs_source_box);
			auto control_box = new Box(GtkOrientation.HORIZONTAL,0);
			_status_label = new Label(" Stopped ");
			try {
				auto status = ui.elder("status");
				if (status == "stopped") _status_label.setLabel(" Stopped ");
				if (status == "running") {
					string active_source = ui.elder("current");
					_status_label.setLabel(" Running      " ~ active_source);
				}
				if (status == "done")    _status_label.setLabel(" Done ");
				if (status == "paused")  _status_label.setLabel(" Paused ");
			} catch(Exception e) {}
			_rate_label = new Label(" Rate(evt/s) = 0");
			control_box.append(new Label(" Acquisition Control: "));
			_start_acquisition_button = new Button("start",
				delegate(Button button) {
					import ui;
					try {
						import std.stdio;
						import std.string;
						string config_filename = strip(_elder_config_file_chooser_button.getFilename);
						string[] sources = _mbs_source.getText().strip.split;
						string source;
						string[] more_sources;
						if (sources.length > 0) {
							source = sources[0];
							more_sources = sources[1..$];
						}
						import std.path;
						auto status = ui.elder("status");
						if (status == "stopped") {
							ui.elder("start", relativePath(config_filename), source, more_sources);
						} else if (status == "running" || status == "paused" || status == "done") {
							ui.elder("restart", relativePath(config_filename), source, more_sources);
						}
						string active_source = ui.elder("current");
						_status_label.setLabel(" Running      " ~ active_source);
						_start_acquisition_button.setLabel(" restart ");
						_pause_acquisition_button.setLabel(" pause ");
						_pause_acquisition_button.setSensitive(true);
						_stop_acquisition_button.setSensitive(true);
						_mbs_source.setSensitive(false);
						_mbs_source_select_button.setSensitive(false);
						_elder_config_file_chooser_button.setSensitive(false);
					}
					catch(Exception e) { import std.stdio; writeln("start button error: ", e.msg); }
				});
			_pause_acquisition_button = new Button("pause", delegate(Button button) {
					try {
						auto status = ui.elder("status");
						if (status == "paused") {
							ui.elder("continue");
							_status_label.setLabel(" Running ");
							string active_source = ui.elder("current");
							_status_label.setLabel(" Running      " ~ active_source);
							_pause_acquisition_button.setLabel(" pause ");
						}
						if (status == "running") {
							ui.elder("pause");
							_status_label.setLabel(" Paused ");
							_pause_acquisition_button.setLabel(" continue ");
						}
					}
					catch(Exception e) {}
				});
			try {
				auto status = ui.elder("status");
				if (status == "stopped") _pause_acquisition_button.setLabel(" pause ");
				if (status == "running") _pause_acquisition_button.setLabel(" pause ");
				if (status == "paused")  _pause_acquisition_button.setLabel(" continue ");
			} catch(Exception e) {}

			_stop_acquisition_button = new Button("stop", delegate(Button button) {
					import ui;
					try {
						ui.elder("stop");
						_status_label.setLabel(" Stopped ");
						_pause_acquisition_button.setLabel(" pause ");
						_start_acquisition_button.setLabel(" start ");
						_stop_acquisition_button.setSensitive(false);
						_pause_acquisition_button.setSensitive(false);
						_mbs_source.setSensitive(true);
						_mbs_source_select_button.setSensitive(true);
						_elder_config_file_chooser_button.setSensitive(true);

					}
					catch(Exception e) {}
				});

			try {
				import ui;
				auto status = ui.elder("status");
				if (status == "stopped") {
					_stop_acquisition_button.setSensitive(false);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(true);
					_mbs_source_select_button.setSensitive(true);
					_elder_config_file_chooser_button.setSensitive(true);
				}
				if (status == "running") {
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(true);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "done") {
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "paused") {
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
			} catch (Exception e) {}
			control_box.append(_start_acquisition_button);
			control_box.append(_pause_acquisition_button);
			control_box.append(_stop_acquisition_button);
			box.append(control_box);
			box.append(new Separator(GtkOrientation.HORIZONTAL));

			auto status_box = new Box(GtkOrientation.HORIZONTAL,0);
			status_box.append(_status_label);
			box.append(status_box);

			auto rate_box = new Box(GtkOrientation.HORIZONTAL,0);
			rate_box.append(_rate_label);
			box.append(rate_box);
			import gtk.Widget;
			addOnHide(delegate(Widget widget){
				elder_support.state.winopen = false;
				writeln("exit onHide callback");
			});
			add(box);

			string previous_sources;
			int current_source_request_in_flight = 0;
			string active_source;
			bool check_and_update_status(bool result) {
				string status = ui.elder("status"); // check frequently if the status was changed from console user interface
				if (status == "running") {
					// don't use ui.elder("current") because it may block
					import elder_support;
					import std.concurrency;
					if (elder_support.running && (current_source_request_in_flight == 0)) {
						elder_support.tid.send(MsgGetCurrentSource());
						++current_source_request_in_flight;
					}
					if (current_source_request_in_flight > 0) {
						import std.datetime;
						if (receiveTimeout(0.msecs, (MsgCurrentSource msg) {active_source = msg.name.dup;})) // receiveTimeout returns false if timeout was hit
						{
							import std.conv;
							--current_source_request_in_flight;
						}
					}
					if (active_source !is null) _status_label.setLabel(" Running      " ~ active_source);
					else                        _status_label.setLabel(" Running ");
					_pause_acquisition_button.setLabel(" pause ");
					_start_acquisition_button.setLabel(" restart ");
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(true);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "done") {
					_status_label.setLabel(" Done ");
					_pause_acquisition_button.setLabel(" pause ");
					_start_acquisition_button.setLabel(" restart ");
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "paused") {
					_status_label.setLabel(" Paused ");
					_pause_acquisition_button.setLabel(" continue ");
					_stop_acquisition_button.setSensitive(true);
					_pause_acquisition_button.setSensitive(true);
					_mbs_source.setSensitive(false);
					_mbs_source_select_button.setSensitive(false);
					_elder_config_file_chooser_button.setSensitive(false);
				}
				if (status == "stopped") {
					if (current_source_request_in_flight > 0) {
						import std.concurrency;
						receive((MsgCurrentSource msg) {});
						current_source_request_in_flight--;
					}

					_status_label.setLabel(" Stopped ");
					_pause_acquisition_button.setLabel(" pause ");
					_start_acquisition_button.setLabel(" start ");
					_stop_acquisition_button.setSensitive(false);
					_pause_acquisition_button.setSensitive(false);
					_mbs_source.setSensitive(true);
					_mbs_source_select_button.setSensitive(true);
					_elder_config_file_chooser_button.setSensitive(true);
				}
				import std.path;
				string configfile = absolutePath(ui.elder("config"));
				import std.stdio;
				if (_elder_config_file_chooser_button.getFilename != configfile) {
					_elder_config_file_chooser_button.setFilename(configfile);
				}
				import std.array;
				string sources = ui.elder("source");
				if (sources !is null && sources != previous_sources) {
					_mbs_source.setText(sources);
					previous_sources = sources;
				}
				return result;
			}
			_status_update_timeout = new Timeout(1000, delegate bool() {
				try {
					return check_and_update_status(true);
				} catch (Exception e) {
				}
				return true;
			});
			// only once immedeately
			new Timeout(10, delegate bool() {
				try {
					return check_and_update_status(false);
				} catch (Exception e) {
				}
				return false;
			});

			int rate_request_in_flight = 0;
			_rate_timeout = new Timeout(100, delegate bool() {
				import elder_support;
				import std.concurrency;
				if (elder_support.running && (rate_request_in_flight == 0)) {
					elder_support.tid.send(MsgGetRate());
					++rate_request_in_flight;
				}
				if (rate_request_in_flight > 0) {
					double rate_result = 0.0;
					import std.datetime;
					if (receiveTimeout(0.msecs, (MsgRate msg) {rate_result = msg.rate;})) // receiveTimeout returns false if timeout was hit
					{
						import std.conv;
						_rate_label.setLabel(" Rate(evt/s) = " ~ rate_result.to!string);
						--rate_request_in_flight;
					}
				}
				if (!elder_support.running) {
					_rate_label.setLabel(" Rate(evt/s) = 0");
				}
				return true;
			});

			showAll();
		} else {
			// nothing yet for gtk4 - same as ElderPtWindow's own doc comment
		}
	}
}

}
