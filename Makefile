# Desktop Friends. Needs only the Command Line Tools (Swift 6) and, for assets, Blender.
APP := build/DesktopFriends.app
BIN := $(APP)/Contents/MacOS/DesktopFriends

.PHONY: run app release measure-build measure test assets clean

# Build a debug app bundle and launch it. Quits a copy that is already running first,
# otherwise `open` would just bring the old build to the front.
run: app
	-@pkill -x DesktopFriends 2>/dev/null; true
	@sleep 0.5
	open $(APP)

app:
	scripts/bundle.sh debug

# Optimized build for daily use (ignores all DF_* developer switches).
release:
	scripts/bundle.sh release

# Optimized build that still reads DF_* switches, for CPU and RAM measurements.
measure-build:
	scripts/bundle.sh release -Xswiftc -DDF_DEV_SWITCHES

# The Command Line Tools keep the Swift Testing macro plugin in a subfolder the compiler
# does not search by default, so point at it.
TESTING_PLUGINS := $(shell dirname $$(dirname $$(xcrun -f swift)))/lib/swift/host/plugins/testing

test:
	swift test -Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS)

# CPU and memory per behavior (shows the dog on screen for a few minutes).
measure: measure-build
	scripts/measure.sh

# Re-convert source models into Resources/Models with headless Blender.
assets:
	tools/convert_all.sh

clean:
	rm -rf .build build

# Our own dogs, made from code (see tools/dogs). Mesh first (slow, cached), then movement.
# `make corgi`, or `make dog-<name>` for any name in tools/dogs/breeds.py.
BLENDER_RUN = blender -b --factory-startup -noaudio --python-exit-code 1 --python
.PHONY: corgi
corgi: dog-corgi
dog-%: build/%-mesh.npz
	DOG=$* $(BLENDER_RUN) tools/dogs/motion.py -- $(CURDIR)/build/$*-mesh.npz $(CURDIR)/$(or $(MODELS),Resources/Models)/$*

.PRECIOUS: build/%-mesh.npz
build/%-mesh.npz: tools/dogs/shape.py tools/dogs/mesh.py tools/dogs/breeds.py tools/dogs/anatomy.py
	mkdir -p build
	DOG=$* $(BLENDER_RUN) tools/dogs/mesh.py -- $(CURDIR)/build/$*-mesh.npz
