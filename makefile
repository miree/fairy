###############################################################################
# Choose your D compiler
###############################################################################
DC=ldc  # LDC on Arch Linux 
#DC=ldc2 # LDC on Debian Linux
#DC=dmd

# Replace -L with -L-L and -l with -L-l in pkg-config output
# (all linker arguments start with -L for the D compilers LDC or DMD)
# elderpt-0.1 belongs to the ORIGINAL elderpt project - only the
# `fairy`/`cli-dmd` targets above need it (they're built with
# --d-version=elderpt and actually link libelderpt). The
# fairy-elder* targets below use their own ELDER_LD_FLAGS instead:
# built with --d-version=elder, ALL of fairy's version(elderpt) code
# blocks are excluded from compilation, so the resulting binary
# carries no libelderpt reference at all (ldd it) - and machines
# installing elder (this project) without the original elderpt
# installed must not get a "Package elderpt-0.1 was not found"
# pkg-config error from `make install-all`.
LD_FLAGS = `pkg-config --libs elderpt-0.1 gsl | sed -e 's/-L/-L-L/g' | sed -e 's/-l/-L-l/g'`
ELDER_LD_FLAGS = `pkg-config --libs gsl | sed -e 's/-L/-L-L/g' | sed -e 's/-l/-L-l/g'`

# for some reason the --cflags of gtkd-3 pkg-config return -pthread. filter it out!
CFLAGS = `pkg-config --cflags gtkd-3 | sed -e 's/-pthread/ /'` \
         -link-defaultlib-shared \
         -O4

##############################################################################
# Main Target: The canonical fairy gui version is at the moment with Gtk3
###############################################################################
fairy: src/*.d src/mbsapi/*.c 
	$(DC) -Isrc -i src/app.d src/mbsapi/*.c -of=fairy --d-version=gtk3 --d-version=elderpt $(LD_FLAGS) $(CFLAGS)

##############################################################################
# Command line interface version without any gui support and 
# always dmd compiler for fast builds
##############################################################################
cli-dmd: src/*.d
	dmd -Isrc -i src/app.d -of=fairy $(LD_FLAGS)

##############################################################################
# elder-support build (headless console, no GUI backend - see
# src/elder_support.d's own doc comment). Needs elder itself one level
# up (this is meant to be built from inside elder's own "fairy"
# submodule checkout - see elder/.gitmodules).
##############################################################################
ELDER_DIR = ..

elder_processor.o: $(ELDER_DIR)/cpp/processor.cpp $(ELDER_DIR)/cpp/processor.hpp
	g++ -std=c++17 -fPIC -Wall -c $(ELDER_DIR)/cpp/processor.cpp -o elder_processor.o

# test_elder.config/test_elder_mbs.config/test_random_no_source.config
# all need these at runtime (elder.library_loader's findLibraryFile(),
# via defaultLibrarySearchPaths in elder_support.d) - they're
# gitignored build artifacts in elder itself, so a fresh clone (or a
# `make clean` there) always needs this.
elder-plugins:
	$(MAKE) -C $(ELDER_DIR) -f Makefile.dev plugins/example/libelderexample.so plugins/mbs/libeldermbs.so plugins/example_d/libelderexample_d.so plugins/std/libelderstd.so

fairy-elder: src/*.d src/mbsapi/*.c elder_processor.o elder-plugins
	dmd -Isrc -I$(ELDER_DIR)/source -J$(ELDER_DIR)/cpp -i src/app.d src/mbsapi/*.c elder_processor.o \
		$(ELDER_DIR)/source/elder/parameter_store.d $(ELDER_DIR)/source/elder/event_injector.d $(ELDER_DIR)/source/elder/log_sink.d \
		-of=fairy-elder -version=elder -L--export-dynamic -L-lstdc++ -L-ldl $(ELDER_LD_FLAGS)

# Same as fairy-elder, but with the real GTK3 GUI backend - MUST use
# $(DC) (ldc), never dmd: the system libgtkd-3.so (pulled in via
# pkg-config gtkd-3, below) is itself built against LDC's own
# druntime/phobos (ldd it and see) - a dmd-built binary linking it
# segfaults immediately on startup from the resulting runtime-ABI
# mismatch between dmd's and ldc's separate D runtimes, not anything
# to do with elder or elder_support.d itself.
fairy-elder-gtk3: src/*.d src/mbsapi/*.c elder_processor.o elder-plugins
	$(DC) -Isrc -I$(ELDER_DIR)/source -J$(ELDER_DIR)/cpp -i src/app.d src/mbsapi/*.c elder_processor.o \
		$(ELDER_DIR)/source/elder/parameter_store.d $(ELDER_DIR)/source/elder/event_injector.d $(ELDER_DIR)/source/elder/log_sink.d \
		-of=fairy-elder-gtk3 --d-version=gtk3 --d-version=elder -L--export-dynamic -L-lstdc++ -L-ldl $(ELDER_LD_FLAGS) $(CFLAGS)

###############################################################################
####  targets below are for unittesting
###############################################################################
test: test-serializeJSON test-transform test-graphics

test-serializeJSON:
	dmd -g -cov -Isrc -i -unittest -main -run src/serializeJSON.d && tail -n 1 src-serializeJSON.lst

test-transform:
	dmd -g -cov -Isrc -i -unittest -main -run src/transform.d     && tail -n 1 src-transform.lst

test-graphics:
	dmd -g -cov -Isrc -i -unittest -main -run src/graphics.d      && tail -n 1 src-graphics.lst

test-expression:
	dmd -g -cov -Isrc -i -unittest -main -run src/expression.d    && tail -n 1 src-expression.lst

test-elder-support: elder_processor.o elder-plugins
	dmd -Isrc -I$(ELDER_DIR)/source -J$(ELDER_DIR)/cpp -unittest -main -i src/elder_support.d src/mbsapi/*.c \
		$(ELDER_DIR)/source/elder/parameter_store.d $(ELDER_DIR)/source/elder/event_injector.d $(ELDER_DIR)/source/elder/log_sink.d \
		elder_processor.o -L-lstdc++ -of=/tmp/elder_support_unittest
	/tmp/elder_support_unittest

# A plain main(), NOT -unittest - src/idle_sync_test.d's own doc
# comment explains why it has to be a standalone program rather than a
# unittest{} block inside elder_support.d itself (where this test
# lived at first): spawning a real, long-lived std.concurrency thread
# from inside make test-elder-support's own combined-module unittest
# binary throws OwnerTerminated the first time run_elder()'s own
# background thread calls receiveTimeout().
test-idle-sync: elder_processor.o elder-plugins
	dmd -Isrc -I$(ELDER_DIR)/source -J$(ELDER_DIR)/cpp -i src/idle_sync_test.d src/mbsapi/*.c \
		$(ELDER_DIR)/source/elder/parameter_store.d $(ELDER_DIR)/source/elder/event_injector.d $(ELDER_DIR)/source/elder/log_sink.d \
		elder_processor.o -L-lstdc++ -of=/tmp/elder_idle_sync_test
	/tmp/elder_idle_sync_test

clean:
	rm -f fairy *.o src/*.i *.lst
